import fs from 'node:fs/promises'
import path from 'node:path'
import { git } from './git.js'
import { runTurn, toolAbout, type HMessage, type ModelClient, type HarnessEvent, type EventSink, type TurnResult, type ImageInput, type ExecuteResult, type Note, type TurnOptions } from './ai/harness.js'
import { WORKING_ROOM } from './ai/compaction.js'
import { FileTools, toolsFor, checkCommand, AGENT_TOOL, PROGRESS_TOOL, type ToolSpec } from './ai/tools.js'
import { Budget } from './ai/spending.js'
import { firstSentence, versionLabel } from './features/naming.js'
import { ASK_SECRET_TOOL } from './features/vault.js'
import { stageAll, staged, leftOutLine } from './security/stage.js'

export interface QuickBuildInput {
  projectDir: string
  message: string
  history: HMessage[]
  /** Pictures attached to this message. */
  images?: ImageInput[]
  rules: string
  projectNotes: string
  milestoneId?: string
  model: ModelClient
  cheap?: ModelClient
  budget: Budget
  askFirst: boolean
  approve: (call: { name: string; input: Record<string, any> }) => Promise<boolean | 'later'>
  /** `helper`: a sub-agent runs it, which can't read the owner's messages. */
  /** `secrets`: names from the owner's vault that something in the command reads by itself. */
  runCommand: (cmd: string, o?: { minutes?: number; helper?: boolean; background?: boolean; about?: string; secrets?: unknown }) => Promise<string>
  /** Until a command in the background ends. */
  wait?: (minutes?: number) => Promise<string>
  /** The AI is finished and its changes get saved next: whatever it left running has to end first. */
  turnEnded?: () => void
  onEvent: (e: HarnessEvent) => void
  /** `helper`: a sub-agent's step, which says nothing about how full the chat is. */
  onLedger: (e: { model: string; usd: number; usage: unknown; approximate: boolean; helper?: boolean }) => void
  allowFileProtocol?: boolean
  /** Replaces the default Quick Build instructions (Guided tasks, plan turns). */
  system?: string
  /** Milestone brief, spec, canvas index, skills list, Remember items (rule 32, 65). */
  extraProtected?: string[]
  /** Canvas, skill, integration and phone tools (rules 31, 65-73). */
  extraTools?: ToolSpec[]
  extraExecute?: (name: string, input: Record<string, any>) => Promise<ExecuteResult>
  /** Actions that always ask, even in Auto-Run: deleting owner canvas items, destructive SQL, write integrations. */
  mustAsk?: (call: { name: string; input: Record<string, any> }) => boolean
  commitSubject?: string
  /** Names a saved change from what was asked and what was done (undefined when the AI couldn't). */
  nameVersion?: (asked: string, did: string) => Promise<string | undefined>
  /** Plan Mode: read and plan only; nothing changes until the owner taps Implement. */
  planOnly?: boolean
  /** The bash-first tools (bash, write_file, edit_file): files and commands are on the same computer. */
  bashTools?: boolean
  /** Steering messages for this run (see TurnOptions.inbox). */
  inbox?: () => Note[]
  /** See TurnOptions.news. */
  news?: () => string[]
  /** See TurnOptions.onHistory. */
  onHistory?: (h: HMessage[]) => void
  /** See TurnOptions.review and onLimit. */
  review?: TurnOptions['review']
  onLimit?: TurnOptions['onLimit']
}

/** Plan Mode keeps only tools that look, never ones that change something. */
export const READ_ONLY_TOOL = /^(list_files|read_file|search_files)$|(_list|_read|_get|_search|_find|_view|_status)$|^(list|read|get|search|find|view)_/
export const PLAN_SYSTEM = 'Plan Mode is on: change no files and run nothing. Look at whatever you need, then reply with a short numbered plan of exactly what you would change and why, in plain words. End by saying the owner can tap Build this plan. Rocket shows that button under a reply with numbered steps, so number only the steps of a plan you could build now: when you answer a question, ask one, or can\'t do what was asked, write plain sentences and don\'t mention the button. The Plan tab (the Roadmap) stays open to you: when the owner asks for a roadmap, milestones or a saved plan, save it there with the milestone tools now, then say so in plain sentences.'

export const QUICK_SYSTEM = 'You are working on the owner\'s app in the project folder. Do everything the owner asked for, with the smallest change that does each part, then reply in one or two plain sentences. When part of it isn\'t done, the reply says so first.'

const PICTURE_TYPES: Record<string, string> = { '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.gif': 'image/gif', '.webp': 'image/webp' }

/** A picture file the AI looks at itself: in the project folder or under /tmp (where it keeps its own screenshots). */
export async function viewImage(projectDir: string, p: string): Promise<ExecuteResult> {
  const root = path.resolve(projectDir)
  const full = p.startsWith('/') ? path.resolve(p) : path.resolve(root, p)
  if (!(full.startsWith(root + path.sep) || full.startsWith('/tmp/'))) throw new Error('give a path in the project folder or under /tmp')
  const mime = PICTURE_TYPES[path.extname(full).toLowerCase()]
  if (!mime) throw new Error('view_image opens png, jpg, gif and webp pictures')
  const bytes = await fs.readFile(full)
  if (bytes.length > 8_000_000) throw new Error('that picture is over 8 MB; make a smaller one')
  return { text: `${path.basename(full)}, ${Math.round(bytes.length / 1024)} KB. The picture is attached so you can look at it.`, images: [{ mime, b64: bytes.toString('base64') }] }
}

export interface QuickBuildResult extends TurnResult {
  commitSha?: string
  /** False when the commit only holds what came with the chat (.rocket/, such as attached photos): the app is as it was. */
  appChanged?: boolean
}

/**
 * Quick Build (build step 3): one reply that changes files becomes one commit and one checkpoint.
 * Commits inside a milestone carry the "Milestone: <id>" trailer (rule 24).
 */
export async function quickBuild(i: QuickBuildInput): Promise<QuickBuildResult> {
  const files = new FileTools(i.projectDir)
  // Plan Mode always looks with the read-only file tools; building gets bash when the computer has the files.
  const all = [...toolsFor('build', { bash: !!i.bashTools && !i.planOnly }).filter((t) => t.name !== 'wait' || i.wait), AGENT_TOOL, ...(i.extraTools ?? [])]
  // Plan Mode keeps the Roadmap tools: the roadmap is the plan itself, not a change to the app.
  const tools = i.planOnly ? all.filter((t) => (!t.write && READ_ONLY_TOOL.test(t.name)) || t.name.startsWith('milestone_')) : all
  const allowed = new Set(tools.map((t) => t.name))
  const system = i.planOnly ? `${i.system ?? QUICK_SYSTEM}\n\n${PLAN_SYSTEM}` : i.system ?? QUICK_SYSTEM
  const protectedParts = [i.rules ? `Owner's Rules:\n${i.rules}` : '', i.projectNotes ? `Project notes (drafted by the assistant):\n${i.projectNotes}` : '', ...(i.extraProtected ?? [])].filter(Boolean)
  let subAgentWrites = 0
  let helper = false
  const execute = async ({ name, input }: { name: string; input: Record<string, any> }): Promise<ExecuteResult> => {
      if (!allowed.has(name)) throw new Error('Plan Mode is on: nothing changes until the owner taps Implement')
      switch (name) {
        case 'agent': {
          // A sub-agent with its own fresh memory and the same tools (no sub-agents of its own). Only its spending and
          // the Stop button reach the chat; its report comes back as this step's result.
          const task = String(input.task ?? '').trim()
          if (!task) throw new Error('task is empty: say what the sub-agent should do and report')
          const label = String(input.label ?? '').trim().slice(0, 80) || task.split('\n')[0].slice(0, 80)
          i.onEvent({ type: 'text', text: `A sub-agent is working on: ${label}` })
          const sink = Object.assign((e: HarnessEvent) => { if (e.type === 'cost') i.onEvent(e) }, { signal: (i.onEvent as EventSink).signal })
          helper = true
          const r = await runTurn({
            system: `${system}\n\nYou are a sub-agent of Rocket's builder, working for the owner on one task. Do it fully with your tools, then reply with a short, plain report: what you did, what you found (exact numbers, files and lines), and anything left. Nobody can answer questions while you work.`,
            protectedParts, history: [{ role: 'user', provenance: 'owner', text: `Task from Rocket's builder (working for the owner):\n${task}` }],
            tools: tools.filter((t) => t.name !== 'agent' && t.name !== 'wait' && t.name !== PROGRESS_TOOL.name && t.name !== ASK_SECRET_TOOL.name), ceiling: WORKING_ROOM, model: i.model, cheap: i.cheap, budget: i.budget,
            approve: i.askFirst ? i.approve : undefined, ask: i.approve, mustAsk: i.mustAsk, onEvent: sink, onLedger: (e) => i.onLedger({ ...e, helper: true }), onLimit: i.onLimit, execute,
          }).finally(() => { helper = false })
          subAgentWrites += r.writes
          return `Sub-agent's report (${r.status === 'done' ? 'finished' : r.status.replace(/_/g, ' ')}):\n${r.text || '(no report)'}`
        }
        case 'list_files': return files.list(input.dir ?? input.path ?? '.')
        case 'search_files': return files.search(input.query, input.dir ?? input.path)
        case 'read_file': return files.read(input.path, input.from)
        case 'write_file': return files.write(input.path, input.content)
        case 'edit_file': return files.edit(input.path, input.old_text, input.new_text, input.replace_all === true)
        case 'bash': return i.runCommand(checkCommand(input.command), { minutes: input.minutes, helper, about: toolAbout(input), background: input.background === true && !helper && !!i.wait, secrets: input.secrets })
        case 'wait': return i.wait!(input.minutes)
        case 'view_image': return viewImage(i.projectDir, String(input.path ?? ''))
        case 'delete_file': return files.remove(input.path)
        case 'run_command': {
          return i.runCommand(checkCommand(input.command))
        }
        default:
          if (i.extraExecute) return i.extraExecute(name, input)
          throw new Error(`no such tool ${name}`)
      }
  }
  const result = await runTurn({
    system, protectedParts,
    history: [...i.history, { role: 'user', provenance: 'owner', text: i.message, ...(i.images?.length ? { images: i.images } : {}) }],
    tools,
    model: i.model,
    cheap: i.cheap,
    budget: i.budget,
    approve: i.askFirst ? i.approve : undefined,
    ask: i.approve,
    mustAsk: i.mustAsk,
    onEvent: i.onEvent,
    onLedger: i.onLedger,
    inbox: i.inbox,
    news: i.news,
    ceiling: WORKING_ROOM,
    onHistory: i.onHistory,
    review: i.review,
    onLimit: i.onLimit,
    execute,
  })
  i.turnEnded?.()
  let commitSha: string | undefined
  let appChanged: boolean | undefined
  if (result.writes + subAgentWrites > 0 && !i.planOnly) {
    const g = (a: string[]) => git(i.projectDir, a, { allowFileProtocol: i.allowFileProtocol })
    const left = await stageAll(i.projectDir, g)
    if (await staged(g)) {
      // What changed, never the first words of the request: that's how the owner finds a version again in History.
      const subject = (i.commitSubject ?? (await i.nameVersion?.(i.message, result.text)) ?? firstSentence(result.text) ?? 'Changed the app').slice(0, 72)
      const trailer = i.milestoneId ? `\n\nMilestone: ${i.milestoneId}` : ''
      await g(['commit', '-q', '-m', `${subject}${trailer}`])
      commitSha = await g(['rev-parse', 'HEAD'])
      appChanged = (await g(['show', '--name-only', '--pretty=format:', 'HEAD'])).split('\n').some((f) => f && !f.startsWith('.rocket/'))
    }
    if (left.length) result.text = `${result.text}\n\n${leftOutLine(left)}`.trim()
  }
  return { ...result, commitSha, appChanged }
}

/** In a project's .rocket folder but no part of its versions: the files and photos the owner sent in the chat. */
const SENT = ['.rocket/files', '.rocket/attachments']

/** The .env files git leaves alone, wherever they are, except in folders it leaves alone altogether (node_modules). */
async function ignoredSettings(g: (a: string[]) => Promise<string>): Promise<string[]> {
  const all = (await g(['ls-files', '-z', '--others', '--ignored', '--exclude-standard', '--', ':(glob)**/.env*']).catch(() => '')).split('\0').filter(Boolean)
  const folders = [...new Set(all.map((f) => path.posix.dirname(f)).filter((d) => d !== '.'))]
  const out = folders.length ? (await g(['-c', 'core.quotePath=false', 'check-ignore', '--', ...folders]).catch(() => '')).split('\n') : []
  const skip = new Set(out)
  return all.filter((f) => !skip.has(path.posix.dirname(f)))
}

/** Empties a folder, except .git and `keep` (paths in it). */
async function clear(root: string, keep: Set<string>, at = '') {
  for (const e of await fs.readdir(path.join(root, at), { withFileTypes: true })) {
    const rel = at ? `${at}/${e.name}` : e.name
    if (rel === '.git' || keep.has(rel)) continue
    if (e.isDirectory() && [...keep].some((k) => k.startsWith(`${rel}/`))) await clear(root, keep, rel)
    else await fs.rm(path.join(root, rel), { recursive: true, force: true })
  }
}

/** A restore is a new commit that puts the files back as they were at a checkpoint (step 2). */
export async function restoreTo(projectDir: string, sha: string, opts: { allowFileProtocol?: boolean } = {}): Promise<string> {
  const g = (a: string[]) => git(projectDir, a, opts)
  if (!/^[0-9a-f]{7,40}$/.test(sha)) throw new Error('bad checkpoint id')
  await g(['rm', '-r', '-q', '--cached', '.'])
  // Settings git was told to leave alone (.env, also app/.env) aren't in any version either, so nothing could put them back.
  const settings = await ignoredSettings(g)
  await clear(projectDir, new Set([...settings, ...SENT]))
  await g(['checkout', sha, '--', '.'])
  // An older .gitignore may not know them, and they must never be saved with the app.
  if (settings.length) {
    const exclude = path.join(projectDir, '.git', 'info', 'exclude')
    const cur = await fs.readFile(exclude, 'utf8').catch(() => '')
    const missing = settings.map((s) => `/${s}`).filter((l) => !cur.split('\n').includes(l))
    if (missing.length) {
      await fs.mkdir(path.dirname(exclude), { recursive: true })
      await fs.writeFile(exclude, `${cur}${cur && !cur.endsWith('\n') ? '\n' : ''}${missing.join('\n')}\n`)
    }
  }
  await g(['add', '-A'])
  const was = versionLabel(await g(['log', '-1', '--pretty=format:%s', sha])).replace(/^Went back to: /, '')
  await g(['commit', '-q', '--allow-empty', '-m', `Went back to: ${was}`.slice(0, 100)])
  return g(['rev-parse', 'HEAD'])
}

/** History sheet: one line per checkpoint. */
export async function history(projectDir: string, limit = 50, opts: { allowFileProtocol?: boolean } = {}) {
  const out = await git(projectDir, ['log', `-${limit}`, '--pretty=format:%H%x09%cI%x09%s'], opts)
  return out ? out.split('\n').map((l) => { const [sha, at, ...subject] = l.split('\t'); return { sha, at, subject: versionLabel(subject.join(' ')) } }) : []
}
