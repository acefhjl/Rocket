import { describe, it, expect } from 'vitest'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { startApp, scripted, money } from './helpers.js'
import { Commands } from '../src/commands.js'
import { tidyThinking, liveThinking, BASE_RULES, type HarnessEvent } from '../src/ai/harness.js'
import { projectKinds, skillsForWork } from '../src/features/projectKind.js'
import { connectorsPrompt } from '../src/sprite.js'
import { recordStep } from '../src/app.js'
import { continued } from '../src/features/chats.js'

/**
 * 26 Dec, Cultivationmmo: "the file picker doesn't work" took 37 minutes and came back broken. The AI read a web guide
 * and a picture guide for an iPhone fix, opened an empty Canvas, checked the plan, waited 20 minutes on a compile that
 * was stuck, built the .ipa by hand on Linux because it thought it had to ask before using the Mac, and never ran it.
 */
const dir = () => fs.mkdtempSync(path.join(os.tmpdir(), 'straight-'))
const put = (root: string, files: Record<string, string>) => {
  for (const [rel, text] of Object.entries(files)) { fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true }); fs.writeFileSync(path.join(root, rel), text) }
  return root
}
const alive = (pid: number) => { try { process.kill(pid, 0); return !/^State:\s+Z/m.test(fs.readFileSync(`/proc/${pid}/status`, 'utf8')) } catch { return false } }
const until = async (f: () => boolean, ms = 4000) => { const end = Date.now() + ms; while (!f() && Date.now() < end) await new Promise((r) => setTimeout(r, 20)); return f() }
const pidIn = (text: string) => Number(/kill -- -(\d+)/.exec(text)?.[1])

describe('a command that takes long', () => {
  const quick = (more: object = {}) => new Commands({ logDir: dir(), tickMs: 20, quietMs: 60_000, lookMs: 60_000, graceMs: 50, ...more })

  it('gives the same answer as before when it finishes', async () => {
    const c = quick()
    expect(await c.run('job', 'echo hi; exit 3', dir())).toBe('exit 3\nhi\n')
  })

  it('comes back when it has gone silent and does nothing, and can be stopped', async () => {
    const c = quick({ quietMs: 150 })
    const r = await c.run('job', 'echo compiling; sleep 30', dir())
    expect(r).toMatch(/^still running/)
    expect(r).toContain('compiling')
    expect(r).toMatch(/printed nothing/)
    expect(alive(pidIn(r))).toBe(true)
    c.end('job')
    expect(await until(() => !alive(pidIn(r)))).toBe(true)
  })

  it('is left alone while it works without printing, until it is time to look', async () => {
    const c = quick({ quietMs: 200, lookMs: 900 })
    const at = Date.now()
    const r = await c.run('job', 'while :; do :; done', dir())
    expect(Date.now() - at).toBeGreaterThanOrEqual(850)
    expect(r).toMatch(/^still running/)
    expect(r).not.toMatch(/probably stuck/)
    c.end('job')
  })

  it('goes on in the background and keeps what it prints', async () => {
    const c = quick({ lookMs: 100 })
    const r = await c.run('job', 'echo first; sleep 0.5; echo second', dir())
    const log = /(\/\S+\.log)/.exec(r)![1]
    expect(await until(() => fs.readFileSync(log, 'utf8').includes('second'))).toBe(true)
    expect(fs.readFileSync(log, 'utf8')).toBe('first\nsecond\n')
  })

  it('waits as long as the AI said, up to an hour', async () => {
    const c = quick({ lookMs: 50 })
    expect(await c.run('job', 'sleep 0.4; echo done', dir(), { minutes: 1 })).toBe('exit 0\ndone\n')
  })

  it('comes back at once when the owner writes', async () => {
    const c = quick()
    let waiting = false
    setTimeout(() => { waiting = true }, 100)
    const r = await c.run('job', 'sleep 30', dir(), { waiting: () => waiting })
    expect(r).toMatch(/owner (has )?sent/i)
    c.end('job')
  })

  it('ends at once when the owner taps Stop', async () => {
    const c = quick()
    const stop = new AbortController()
    const d = dir()
    setTimeout(() => stop.abort(), 100)
    const at = Date.now()
    await c.run('job', 'echo $$ > pid; sleep 30', d, { signal: stop.signal })
    expect(Date.now() - at).toBeLessThan(3000)
    expect(await until(() => !alive(Number(fs.readFileSync(path.join(d, 'pid'), 'utf8'))))).toBe(true)
  })

  it("doesn't wait for a server it left running", async () => {
    const c = quick()
    const at = Date.now()
    const r = await c.run('job', 'sleep 30 & echo started', dir())
    expect(Date.now() - at).toBeLessThan(4000)
    expect(r).toMatch(/^exit 0\nstarted/)
    c.end('job')
  })
})

describe('a long command inside a reply', () => {
  const setup = async (hold: string) => {
    const seen: any[][] = []
    const t = await startApp({ localCommands: true, commands: new Commands({ logDir: dir(), tickMs: 20, graceMs: 50 }), model: () => scripted([
      () => ({ calls: [{ name: 'bash', input: { command: hold } }] }),
      (i) => { seen.push(i.messages); return { text: 'Looking into it.' } },
    ]) })
    const q = await t.call('POST', '/quick-build', { slug: 'demo', threadId: 'demo', message: 'build it', history: [], ...money })
    const pidFile = path.join(t.root, 'bc', 'projects', 'demo', 'pid')
    expect(await until(() => fs.existsSync(pidFile) && fs.readFileSync(pidFile, 'utf8').trim().length > 0)).toBe(true)
    return { t, id: q.body.jobId as string, pid: Number(fs.readFileSync(pidFile, 'utf8')), seen }
  }

  it("lets the owner's message through, and doesn't outlive the reply", async () => {
    const { t, id, pid, seen } = await setup('echo $$ > pid; echo building; sleep 60')
    await t.call('POST', `/jobs/${id}/steer`, { text: 'what are you doing', threadId: 'demo' })
    expect((await t.waitFor(id)).text).toBe('Looking into it.')
    expect(seen[0].find((m) => m.role === 'tool').result).toMatch(/still running[\s\S]*building/)
    expect(seen[0].at(-1).text).toContain('what are you doing')
    expect(await until(() => !alive(pid))).toBe(true)
    t.close()
  })

  it('ends with Stop', async () => {
    const { t, id, pid } = await setup('echo $$ > pid; sleep 60')
    await t.call('POST', `/jobs/${id}/stop`)
    expect((await t.waitFor(id)).type).toBe('failed')
    expect(await until(() => !alive(pid))).toBe(true)
    t.close()
  })
})

describe('what the AI remembers between messages', () => {
  const ask = (message: string, history: object[], more: object = {}) => ({ slug: 'demo', threadId: 'demo', message, history, ...money, ...more })
  const looked = { calls: [{ name: 'list_files', input: {} }] }
  const you = (content: string) => ({ role: 'user', content })
  const it_ = (content: string) => ({ role: 'assistant', content })

  async function twoTurns(first: object, history: object[], during?: (t: any, jobId: string) => Promise<void>, hold?: Promise<void>, holdAt = 1) {
    let step = 0
    let messages: any[] = []
    const t = await startApp({ model: () => ({ ...scripted([]), step: async (i: any) => {
      step++
      // Rocket adds a language reminder in front of the newest message.
      messages = i.messages.map((m: any) => ({ ...m, ...(m.text ? { text: m.text.replace(/^<rocket-reminder>[\s\S]*?<\/rocket-reminder>\s*/, '') } : {}) }))
      if (step === holdAt) await hold
      if (step === 1) { return { text: '', toolCalls: [{ id: 'a', name: looked.calls[0].name, input: {} }], usage: { input: 1, output: 1, cacheRead: 0, cacheWrite: 0 }, finish: 'tool_calls' as const } }
      return { text: 'Fixed.', toolCalls: [], usage: { input: 1, output: 1, cacheRead: 0, cacheWrite: 0 }, finish: 'stop' as const }
    } }) })
    const q = await t.call('POST', '/quick-build', first)
    if (during) await during(t, q.body.jobId)
    await t.waitFor(q.body.jobId)
    await t.waitFor((await t.call('POST', '/quick-build', ask('and now?', history))).body.jobId)
    t.close()
    return messages
  }

  it('is kept after a message with photos', async () => {
    const m = await twoTurns(ask('Nope.', [], { images: [{ mime: 'image/jpeg', b64: Buffer.from('x').toString('base64') }] }), [you('Nope.\n📎 1 photo'), it_('Fixed.')])
    expect(m.some((x) => x.role === 'tool' && x.toolName === 'list_files')).toBe(true)
  })

  it('is kept after the owner wrote while it worked', async () => {
    let go = () => {}
    const hold = new Promise<void>((r) => { go = r })
    const m = await twoTurns(ask('fix the picker', []), [you('fix the picker'), you('Steering: what are you doing'), it_('Fixed.')],
      async (t, id) => { await t.call('POST', `/jobs/${id}/steer`, { text: 'what are you doing', threadId: 'demo' }); go() }, hold)
    expect(m.some((x) => x.role === 'tool' && x.toolName === 'list_files')).toBe(true)
  })

  it('is kept after Stop, with what the stopped reply had done', async () => {
    let go = () => {}
    const hold = new Promise<void>((r) => { go = r })
    const m = await twoTurns(ask('fix the picker', []), [you('fix the picker')],
      async (t, id) => { while (!t.events.some((e: any) => e.event?.type === 'tool')) await new Promise((r) => setTimeout(r, 5)); await t.call('POST', `/jobs/${id}/stop`); go() }, hold, 2)
    expect(m.filter((x) => x.role === 'user').map((x) => x.text)).toEqual(['fix the picker', 'and now?'])
    expect(m.some((x) => x.role === 'assistant' && x.toolCalls?.length)).toBe(true)
    // Every tool call has its answer: an AI service refuses the chat otherwise.
    const calls = m.flatMap((x) => (x.role === 'assistant' ? (x.toolCalls ?? []).map((c: any) => c.id) : []))
    expect(m.filter((x) => x.role === 'tool').map((x) => x.toolCallId)).toEqual(calls)
  })

  it('goes on with the messages this computer never got', async () => {
    const m = await twoTurns(ask('one', []), [you('one'), it_('Fixed.'), you('two'), it_('Offline answer.')])
    expect(m.some((x) => x.role === 'tool')).toBe(true)
    expect(m.filter((x) => x.role !== 'tool').map((x) => x.text).slice(-4)).toEqual(['Fixed.', 'two', 'Offline answer.', 'and now?'])
  })

  it('goes back to before a message the owner took back (Edit, Try again)', () => {
    const owner = (text: string) => ({ role: 'user' as const, provenance: 'owner' as const, text })
    const ai = (text: string) => ({ role: 'assistant' as const, text })
    const saved = [owner('one'), ai('read a lot'), owner('two\n\n(Attached 1 photo)'), ai('half'), owner('The owner adds, while you work (steering; follow it from here on): hey'), ai('more')]
    expect(continued(saved, ['one', 'two'], [owner('one'), ai('read')])).toEqual(saved.slice(0, 2))
    expect(continued(saved, ['one', 'two'], [])).toBeUndefined()
    // The first messages were summed up already: nothing to go back to.
    expect(continued(saved.slice(2), ['one', 'two'], [owner('one')])).toBeUndefined()
    // Compact replaced the chat with a summary.
    expect(continued(saved, ['one', 'two'], [owner('Summary of the earlier part of this chat'), owner('two')])).toBeUndefined()
    // The same words twice are two messages.
    expect(continued([owner('go'), ai('a')], ['go'], [owner('go'), ai('a'), owner('go'), ai('b')])).toEqual([owner('go'), ai('a'), owner('go'), ai('b')])
  })

  it('goes back to before a message sent while it worked, when the owner edits that one', () => {
    const owner = (text: string) => ({ role: 'user' as const, provenance: 'owner' as const, text })
    const ai = (text: string) => ({ role: 'assistant' as const, text })
    const along = (text: string) => owner(`The owner adds, while you work (steering; follow it from here on): ${text}`)
    const saved = [owner('one'), ai('read a lot'), along('in red'), ai('red'), along('in blue\n\n(Attached 1 photo)'), ai('blue')]
    const cut = continued(saved, ['one'], [owner('one'), owner('Steering: in red')])!
    expect(cut.slice(0, 4)).toEqual(saved.slice(0, 4))
    expect(JSON.stringify(cut)).not.toContain('blue')
    expect(cut.at(-1)!.role).toBe('assistant')
    // Nothing taken back: all of it stays.
    expect(continued(saved, ['one'], [owner('one'), owner('Steering: in red'), owner('Steering: in blue\n📎 1 photo'), ai('blue')])).toEqual(saved)
    // One this computer never got (it was stopped first) isn't a sign that anything was taken back.
    expect(continued(saved, ['one'], [owner('one'), owner('Steering: in red'), owner('Steering: in blue'), owner('Steering: stop'), ai('blue')])).toEqual(saved)
  })

  it('starts from the chat text again after the first message was edited', async () => {
    const m = await twoTurns(ask('one', []), [])
    expect(m.map((x) => x.text)).toEqual(['and now?'])
  })
})

describe('what the AI is told before it starts', () => {
  const ios = { 'Game/native/ios/project.yml': 'name: Retold\ntargets:\n  Retold:\n    platform: iOS\n', 'Game/crates/core/src/lib.rs': '' }

  it('knows what kind of project it is', async () => {
    expect(await projectKinds(put(dir(), ios))).toMatchObject({ iphone: 'Game/native/ios', web: false })
    expect(await projectKinds(put(dir(), { 'index.html': '', 'package.json': '{"devDependencies":{"vite":"1"}}' }))).toMatchObject({ iphone: undefined, web: true })
    expect(await projectKinds(put(dir(), { 'app.json': '{"expo":{}}', 'package.json': '{"dependencies":{"expo":"1"}}' }))).toMatchObject({ iphone: '.', web: false })
    expect(await projectKinds(put(dir(), { 'README.md': '' }))).toMatchObject({ iphone: undefined, web: false })
  })

  it('offers no web guide for an iPhone app and no iPhone guide for a web app', async () => {
    const s = (name: string, f?: string, scope = 'builtin') => ({ meta: { name, description: name, ...(f ? { metadata: { for: f } } : {}) }, body: '', files: [], scope, trust: 'owner' }) as any
    const all = [s('web-react', 'web'), s('pictures', 'iphone'), s('roadmaps'), s('mine', 'web', 'global')]
    const names = (k: object) => skillsForWork(all, k as any).map((x: any) => x.meta.name)
    expect(names({ iphone: 'ios', web: false })).toEqual(['pictures', 'roadmaps', 'mine'])
    expect(names({ web: true })).toEqual(['web-react', 'roadmaps', 'mine'])
    expect(names({ iphone: 'ios', web: true })).toEqual(['web-react', 'pictures', 'roadmaps', 'mine'])
    // Nothing built yet: it could become either.
    expect(names({ web: false })).toEqual(['web-react', 'pictures', 'roadmaps', 'mine'])
  })

  async function systemFor(files: Record<string, string>) {
    const seen: string[] = []
    const t = await startApp({ localCommands: true, model: () => scripted([() => ({ text: 'ok' })], seen) })
    put(path.join(t.root, 'bc', 'projects', 'demo'), files)
    await t.waitFor((await t.call('POST', '/quick-build', { slug: 'demo', threadId: 'demo', message: 'the file picker is broken', history: [], ...money })).body.jobId)
    t.close()
    return seen[0]
  }

  it('says the Canvas and the Plan are empty, so nobody has to go and look', async () => {
    const s = await systemFor({})
    expect(s).toMatch(/Canvas is empty/)
    expect(s).toMatch(/Plan tab is empty/)
    expect(s).not.toMatch(/iPhone app.*only be built on a Mac/s)
  })

  it('says how an iPhone app gets built and tried', async () => {
    const s = await systemFor(ios)
    expect(s).toContain('Game/native/ios')
    expect(s).toMatch(/only be built and run on a Mac/)
    expect(s).toMatch(/simulator/)
    // Copied in with clone_repo: the repository is named, so the AI doesn't have to find it.
    expect(await systemFor({ ...ios, '.rocket/sources.json': '{"Game":"me/Game"}' })).toMatch(/copied from the owner's repository me\/Game[\s\S]*git clone \S+me\/Game\.git;/)
  })

  it("doesn't have to ask before using the owner's own GitHub", () => {
    const p = connectorsPrompt([{ id: '1', provider: 'github', name: 'GitHub', gatewayBaseUrl: 'https://g/github/1', description: '', categories: [], ai: false, rocket: false }] as any, 'https://g')!
    expect(p).toMatch(/own GitHub repositories[^.]*without asking/)
    expect(p).toMatch(/ask the owner/)
  })

  it('goes straight to the work', () => {
    expect(BASE_RULES).toMatch(/straight to/)
    expect(BASE_RULES).not.toMatch(/Before you build a part of the app they bear on, open them/)
  })
})

describe("the AI's headings in the step list", () => {
  it('keeps only the latest when a thought is nothing but headings', () => {
    expect(tidyThinking('\u200b**Planning picker fix scope****Checking local build tools**')).toBe('**Checking local build tools**')
    expect(tidyThinking('**One**\n\n**Two**')).toBe('**Two**')
    expect(tidyThinking('\u200b')).toBe('')
  })

  it('sets headings apart and leaves the words alone', () => {
    expect(tidyThinking('**One****Two**\n\nThe picker closes too early.')).toBe('**One**\n\n**Two**\n\nThe picker closes too early.')
    expect(tidyThinking('2 **** 3 and `a****b`')).toBe('2 **** 3 and `a****b`')
    expect(tidyThinking('The *file* is **big**.')).toBe('The *file* is **big**.')
  })

  it('does the same while it streams, wherever the pieces are cut', async () => {
    const whole = '\u200b**Planning****Checking tools**\n\nLooking.'
    for (let cut = 1; cut < whole.length; cut++) {
      const out: string[] = []
      const live = liveThinking((e: HarnessEvent) => { if (e.type === 'thinking.delta') out.push(e.text) }, 1)
      live.add(whole.slice(0, cut))
      await new Promise((r) => setTimeout(r, 3))
      live.add(whole.slice(cut))
      live.end()
      expect(out.join('')).toBe('**Planning**\n\n**Checking tools**\n\nLooking.')
    }
  })

  it('is what the saved reply keeps', () => {
    const job: any = {}
    recordStep(job, { type: 'thinking', text: '\u200b**A****B**' })
    expect(job.steps).toEqual([{ kind: 'thought', text: '**B**' }])
  })
})
