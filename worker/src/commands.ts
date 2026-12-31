import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import type { ChildProcess } from 'node:child_process'
import { spawnBash } from './previewAgent.js'
import { hide } from './security/known.js'

/**
 * The AI's commands on Rocket's own computer. A command that finishes answers with its output. One that doesn't is
 * handed back while it carries on, so the AI looks at it instead of sitting in front of it: on 26 Dec a compile waited
 * on its own lock for 20 minutes, printed nothing, and neither the AI nor the owner's message in between got through.
 */
export interface RunOptions {
  /** How long the AI expects it to take: it isn't handed back for its length before that. */
  minutes?: number
  /** The owner tapped Stop: the command ends at once. */
  signal?: AbortSignal
  /** True while a message from the owner waits to be read. */
  waiting?: () => boolean
  /** Start it and answer right away: the AI does something else, and is told when it ends. */
  background?: boolean
  /** What it does, in the owner's words ("Testing the reader on an iPhone"). */
  about?: string
  /** The AI is told when a command that was handed back ends (a chat; not a sub-agent or a check of a plan's step). */
  tells?: boolean
  /** Saved passwords and keys it uses, by name (features/vault.ts). */
  vault?: Record<string, string>
}

interface Running { child: ChildProcess; pid: number; log?: fs.WriteStream; file?: string; about: string; started: number; /** The end of what it printed. */ tail: string; quietSince: number; background?: boolean; tells?: boolean }

/** One that's still going, for the AI and for the line the owner sees. */
export interface Going { pid: number; about: string; ms: number; background: boolean }

const KEEP = 40_000
const SHOW = 20_000
/** Of a command that ended (or is still going) while the AI did something else. */
const TOLD = 6000
const MAX_MINUTES = 60

export class Commands {
  /** Handed back and still going, by the job that started them. */
  private left = new Map<string, Set<Running>>()
  /** What ended since the AI last looked, by job. */
  private ended = new Map<string, string[]>()
  private n = 0
  private readonly o: { logDir: string; tickMs: number; quietMs: number; lookMs: number; graceMs: number; startMs: number }

  constructor(o: Partial<Commands['o']> = {}) {
    this.o = { logDir: path.join(os.tmpdir(), 'rocket-commands'), tickMs: 1000, quietMs: 3 * 60_000, lookMs: 5 * 60_000, graceMs: 5000, startMs: 3000, ...o }
  }

  run(job: string, cmd: string, cwd: string, o: RunOptions = {}): Promise<string> {
    const child = spawnBash(cmd, cwd, o.vault)
    const started = Date.now()
    const r: Running = { child, pid: child.pid ?? 0, about: o.about?.trim() || shortCommand(cmd), started, tail: '', quietSince: started, background: o.background, tells: o.tells || o.background }
    const asked = Number(o.minutes)
    const lookMs = Number.isFinite(asked) && asked > 0 ? Math.min(asked, MAX_MINUTES) * 60_000 : this.o.lookMs
    let out = ''
    let quietSince = started
    let cpuThen = 0
    let printed = false
    // Hidden before it's cut: half a password would no longer be recognised.
    const end = (n: number) => hide(out).slice(-n)
    return new Promise((resolve) => {
      let answered = false
      const answer = (text: string) => {
        if (answered) return
        answered = true
        clearInterval(ticker)
        resolve(text)
      }
      const keep = (b: Buffer) => {
        if (r.file) { r.log?.write(hide(b.toString())); r.tail = hide(r.tail + b.toString()).slice(-TOLD); r.quietSince = Date.now(); return }
        if (answered) return
        out += b.toString()
        if (out.length > KEEP * 1.5) out = out.slice(-KEEP)
        printed = true
        quietSince = Date.now()
        cpuThen = groupCpu(r.pid)
      }
      child.stdout?.on('data', keep)
      child.stderr?.on('data', keep)

      const toFile = () => {
        const file = r.file = path.join(this.o.logDir, `${job.replace(/[^A-Za-z0-9-]/g, '').slice(0, 12)}-${++this.n}.log`)
        r.tail = end(TOLD)
        try {
          fs.mkdirSync(this.o.logDir, { recursive: true })
          fs.writeFileSync(file, hide(out))
          r.log = fs.createWriteStream(file, { flags: 'a' })
          r.log.on('error', () => { /* a full disk: the command itself goes on */ })
        } catch { /* the same */ }
        this.track(job, r)
        return file
      }

      const handBack = (why: string) => {
        const file = toFile()
        if (r.tells) return answer(`still running after ${ago(Date.now() - started)}\n${end(SHOW)}\n[${why} It carries on by itself, and everything it prints goes to ${file}. ` +
          `Work out whether it's getting anywhere (that file, ps, the files it makes). If it is, do another open part of the work meanwhile: you're told when it ends. With nothing else to do, use wait.\n` +
          `If it isn't, stop it with: kill -- -${r.pid}\nthen find out why before you start it again. It ends with your reply.]`)
        answer(`still running after ${ago(Date.now() - started)}\n${end(SHOW)}\n[${why} It carries on by itself, and everything it prints goes to ${file}. ` +
          `Work out whether it's getting anywhere (that file, ps, the files it makes). If it is, do something useful meanwhile or wait for it with: tail --pid=${r.pid} -n 5 -f ${file}\n` +
          `If it isn't, stop it with: kill -- -${r.pid}\nthen find out why before you start it again. It ends with your reply.]`)
      }

      const ticker = setInterval(() => {
        const now = Date.now()
        // A mistake shows at once; everything else goes on by itself while the AI does something else.
        if (o.background && now - started >= this.o.startMs) {
          const file = toFile()
          return answer(`started in the background (pid ${r.pid})\n${end(TOLD)}\n[Everything it prints goes to ${file}. Go on with other open parts of the work now: you're told when it ends. With nothing else left to do, use wait. Stop it with: kill -- -${r.pid}]`)
        }
        if (o.signal?.aborted) { killGroup(r); return answer(`exit 137\n${end(SHOW)}\n[stopped by the owner]`) }
        if (now - started >= this.o.graceMs && o.waiting?.()) return handBack('The owner has sent a message, so this came back early: read it below and answer it first.')
        if (now - quietSince >= this.o.quietMs) {
          const cpu = groupCpu(r.pid)
          // Working without a word (one big compile) is fine until it's time to look; doing nothing isn't.
          if (cpu - cpuThen < ((now - quietSince) / 1000) * 0.05) return handBack(`It has printed nothing for ${ago(now - quietSince)} and is doing next to nothing: it's waiting for something or stuck.`)
          quietSince = now
          cpuThen = cpu
        }
        if (now - started >= lookMs) handBack(printed ? `It hasn't finished in ${ago(now - started)}.` : `It hasn't finished in ${ago(now - started)} and has printed nothing.`)
      }, this.o.tickMs)

      child.on('error', (e) => answer(`exit 127\n${e.message}`))
      const over = (code: number | null) => {
        if (!answered || !r.tells || !this.left.get(job)?.has(r)) return
        this.ended.set(job, [...(this.ended.get(job) ?? []), `"${r.about}" ended after ${ago(Date.now() - started)}: exit ${code ?? 1}\n${r.tail}${r.file ? `\n(everything it printed: ${r.file})` : ''}`])
      }
      child.on('close', (code) => { over(code); this.untrack(job, r); r.log?.end(); answer(`exit ${code ?? 1}\n${end(SHOW)}`) })
      // Something it started (a server) still holds its output open: that isn't a reason to wait.
      child.on('exit', (code) => setTimeout(() => {
        if (answered) {
          // It ended by itself, but what it started goes on: said now, and not again when that ends too.
          if (r.tells) { over(code); r.tells = false; r.background = false }
          return
        }
        r.tells = false
        r.background = false
        this.track(job, r)
        answer(`exit ${code ?? 1}\n${end(SHOW)}\n[something it started is still running; it ends with your reply, or stop it with: kill -- -${r.pid}]`)
      }, Math.min(1500, this.o.tickMs * 2)))
    })
  }

  /** What ended since this was last asked, for the AI to read. */
  news(job: string): string[] {
    const n = this.ended.get(job) ?? []
    this.ended.delete(job)
    return n
  }

  /** What's still going and will be told about when it ends. */
  going(job: string): Going[] {
    return [...(this.left.get(job) ?? [])].filter((r) => r.tells).map((r) => ({ pid: r.pid, about: r.about, ms: Date.now() - r.started, background: !!r.background }))
  }

  /** Nothing else to do: until one of them ends, the owner writes, or the time is up. */
  wait(job: string, o: { minutes?: number; signal?: AbortSignal; waiting?: () => boolean } = {}): Promise<string> {
    const started = Date.now()
    const asked = Number(o.minutes)
    const most = Math.min(Number.isFinite(asked) && asked > 0 ? asked : 30, MAX_MINUTES) * 60_000
    const still = () => [...(this.left.get(job) ?? [])].filter((r) => r.tells).map((r) => `"${r.about}", for ${ago(Date.now() - r.started)} (pid ${r.pid}${r.file ? `, ${r.file}` : ''}). Last lines:\n${r.tail.slice(-1500) || '(nothing printed)'}`).join('\n\n')
    // Silent and doing nothing for long: worth a look before the time is up.
    const cpu = new Map<Running, { at: number; used: number }>()
    const stuck = () => [...(this.left.get(job) ?? [])].find((r) => {
      if (!r.tells) return false
      const c = cpu.get(r)
      if (c && Math.max(c.at, r.quietSince) + this.o.quietMs * 3 > Date.now()) return false
      const used = groupCpu(r.pid)
      const idle = !!c && r.quietSince < c.at && used - c.used < ((Date.now() - c.at) / 1000) * 0.05
      cpu.set(r, { at: Date.now(), used })
      return idle
    })
    return new Promise((resolve) => {
      const look = () => {
        const news = this.news(job)
        const answer = news.length ? `${news.join('\n\n')}${this.going(job).length ? `\n\nStill running: ${still()}` : ''}`
          : o.signal?.aborted ? 'stopped by the owner'
          : !this.going(job).length ? 'Nothing is running in the background.'
          : o.waiting?.() ? `The owner has sent a message, so this came back early: read it below and answer it first.\n\nStill running: ${still()}`
          : Date.now() - started >= most ? `Nothing ended in ${ago(Date.now() - started)}. Still running: ${still()}`
          : silent(stuck())
        if (answer === undefined) return false
        clearInterval(ticker)
        resolve(answer)
        return true
      }
      const silent = (r?: Running) => (r ? `"${r.about}" has printed nothing for ${ago(Date.now() - r.quietSince)} and is doing next to nothing: it's waiting for something or stuck. Look at it (that file, ps) and stop it when it isn't getting anywhere.\n\nStill running: ${still()}` : undefined)
      const ticker = setInterval(look, this.o.tickMs)
      look()
    })
  }

  /** The reply is over: whatever it left running ends too. */
  end(job: string) {
    for (const r of this.left.get(job) ?? []) killGroup(r)
    this.left.delete(job)
    this.ended.delete(job)
  }

  /** "Delete all my data": what long commands printed goes too. */
  async wipe() {
    for (const job of [...this.left.keys()]) this.end(job)
    await fs.promises.rm(this.o.logDir, { recursive: true, force: true })
  }

  private track(job: string, r: Running) { this.left.set(job, (this.left.get(job) ?? new Set()).add(r)) }
  private untrack(job: string, r: Running) { this.left.get(job)?.delete(r) }
}

/** "cd app && npm test -- --run" → "npm test -- --run" */
function shortCommand(cmd: string): string {
  const line = cmd.replace(/^\s*(?:(?:cd|set|export)\s[^;&\n]*(?:&&|;|\n)\s*)+/, '').trim().split('\n')[0]
  return line.length > 80 ? `${line.slice(0, 80)}…` : line
}

function killGroup(r: Running) {
  try { process.kill(-r.pid, 'SIGKILL') } catch { try { r.child.kill('SIGKILL') } catch { /* gone */ } }
}

function ago(ms: number): string {
  const s = Math.round(ms / 1000)
  return s < 90 ? `${s} second${s === 1 ? '' : 's'}` : `${Math.round(s / 60)} minutes`
}

/** Processor time (seconds) used so far by a command and everything it started. 0 where that can't be read. */
export function groupCpu(pgid: number): number {
  let ticks = 0
  let names: string[]
  try { names = fs.readdirSync('/proc') } catch { return 0 }
  for (const p of names) {
    if (!/^\d+$/.test(p)) continue
    try {
      const stat = fs.readFileSync(`/proc/${p}/stat`, 'utf8')
      // The name in brackets may hold spaces; the numbers come after it: state, parent, group, …, user, system, and the same of finished children.
      const f = stat.slice(stat.lastIndexOf(')') + 2).split(' ')
      if (Number(f[2]) === pgid) ticks += Number(f[11]) + Number(f[12]) + Number(f[13]) + Number(f[14])
    } catch { /* ended meanwhile */ }
  }
  return ticks / 100
}
