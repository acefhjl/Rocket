import { afterEach, describe, expect, it } from 'vitest'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { randomUUID } from 'node:crypto'
import { startApp, scripted, money } from './helpers.js'
import { Commands } from '../src/commands.js'
import { recordStep } from '../src/app.js'
import { keepNewest, runTurn, type HarnessEvent, type HMessage } from '../src/ai/harness.js'
import { Budget } from '../src/ai/spending.js'
import { WORKING_ROOM } from '../src/ai/compaction.js'
import { atTheEnd, movedOn, progressLine, progressNudge, readProgress, whileWorking } from '../src/features/progress.js'

/**
 * 27 Dec: "Should be able to tell where the … it's at, slow …, half the shit is blacked out, shit isn't showing, then
 * it'll show, then go back to not showing." A run of 5½ hours: 316 rows of commands, four questions without an answer,
 * 3½ hours spent waiting for one test while seven other steps lay open.
 */
let t: Awaited<ReturnType<typeof startApp>> | undefined
afterEach(() => { t?.close(); t = undefined })
const dir = () => fs.mkdtempSync(path.join(os.tmpdir(), 'where-'))
const until = async (f: () => boolean | Promise<boolean>, ms = 5000) => { const end = Date.now() + ms; while (!(await f()) && Date.now() < end) await new Promise((r) => setTimeout(r, 15)); return f() }
const build = (b: object = {}) => t!.call('POST', '/quick-build', { ...money, slug: 'demo', threadId: 'demo', message: 'Build the whole plan', history: [], ...b })
const inner = (type: string) => t!.events.filter((e) => e.type === 'progress' && e.event?.type === type).map((e) => e.event)
const saved = async () => (await t!.call('GET', '/threads/demo')).body.messages as any[]
const quick = (more: object = {}) => new Commands({ logDir: dir(), tickMs: 15, quietMs: 60_000, lookMs: 60_000, graceMs: 30, startMs: 60, ...more })
const last = (m: any[]) => m.map((x) => x.text ?? x.result ?? '').slice(-4).join('\n---\n')

describe('the steps of a long run', () => {
  const run = (n: number) => {
    const job: any = {}
    for (let i = 0; i < n; i++) {
      recordStep(job, { type: 'thinking', text: `thought ${i} ${'x'.repeat(900)}` })
      recordStep(job, { type: 'tool', name: 'bash', ok: true, detail: '', about: `Doing thing ${i}`, target: `cmd ${i}`, input: `cmd ${i} ${'y'.repeat(1000)}`, output: `${'z'.repeat(3000)} out ${i}` } as HarnessEvent)
      if (i % 100 === 50) recordStep(job, { type: 'text', text: `note ${i}` })
    }
    return job.steps as any[]
  }

  it('all stay, with their words, however long it gets', () => {
    const steps = run(700)
    expect(steps.filter((s) => s.kind === 'tool').map((s) => s.about)).toEqual(Array.from({ length: 700 }, (_, i) => `Doing thing ${i}`))
    expect(steps.filter((s) => s.kind === 'thought')).toHaveLength(700)
    expect(steps.filter((s) => s.kind === 'note')).toHaveLength(7)
    // Every one can still be opened.
    expect(steps.filter((s) => s.kind === 'tool').every((s) => s.input && s.output)).toBe(true)
  })

  it('the newest keep every detail; the oldest are shortened, so the reply stays small enough to save', () => {
    const steps = run(700)
    expect(steps.at(-1).output).toHaveLength(3008)
    expect(steps.at(-2).text.length).toBeGreaterThan(900)
    expect(steps.find((s) => s.kind === 'tool').output.length).toBeLessThan(200)
    expect(JSON.stringify(steps).length).toBeLessThan(800_000)
  })
})

describe('a phone that comes back', () => {
  it('can tell which steps it already has: each has its number', async () => {
    const look = () => ({ calls: [{ name: 'list_files', input: {} }] })
    t = await startApp({ model: () => scripted([look, look, () => ({ text: 'Done.' })]) })
    const id = (await build()).body.jobId
    await t.waitFor(id)
    expect(t.events.filter((e) => e.event?.type === 'tool').map((e) => e.no)).toEqual([0, 1])
    // What isn't a step has none.
    expect(t.events.filter((e) => e.event?.type === 'tool.start').every((e) => e.no === undefined)).toBe(true)
    const job = (await t.call('GET', `/jobs/${id}`)).body
    expect([job.stepCount, job.steps.length]).toEqual([2, 2])
  })
})

describe('where the work is', () => {
  it('says what it is doing now, from the start of a step, also to a phone that comes back', async () => {
    const commands = quick()
    t = await startApp({ localCommands: true, commands, model: () => scripted([
      () => ({ calls: [{ name: 'bash', input: { about: 'Testing the reader on an iPhone.', command: 'sleep 0.6; echo ok' } }] }),
      () => ({ text: 'It works.' }),
    ]) })
    const id = (await build()).body.jobId
    expect(await until(() => inner('tool.start').length > 0)).toBe(true)
    expect(inner('tool.start')[0]).toMatchObject({ name: 'bash', about: 'Testing the reader on an iPhone' })
    expect((await t.call('GET', `/jobs/${id}`)).body.now).toMatchObject({ about: 'Testing the reader on an iPhone', at: expect.any(Number) })
    const done = await t.waitFor(id)
    expect(done.steps[0]).toMatchObject({ kind: 'tool', about: 'Testing the reader on an iPhone', input: 'sleep 0.6; echo ok' })
    expect((await t.call('GET', `/jobs/${id}`)).body.now).toBeUndefined()
  })

  it('a command without its line still runs', async () => {
    t = await startApp({ localCommands: true, model: () => scripted([() => ({ calls: [{ name: 'bash', input: { command: 'echo ok' } }] }), () => ({ text: 'Done.' })]) })
    expect((await t.waitFor((await build()).body.jobId)).steps[0]).toMatchObject({ ok: true, output: 'exit 0\nok\n' })
  })

  it('shows the parts of what was asked while it works, and keeps them with the reply', async () => {
    const parts = [{ title: 'Library', state: 'done' }, { title: 'Page reader', state: 'doing' }, { title: 'Translation', state: 'open' }]
    t = await startApp({ localCommands: true, model: () => scripted([
      () => ({ calls: [{ name: 'show_progress', input: { now: 'Building the page reader…', parts } }, { name: 'bash', input: { about: 'Looking at the reader', command: 'ls' } }] }),
      () => ({ text: 'The reader works; translation is next.' }),
    ]) })
    const id = (await build()).body.jobId
    const done = await t.waitFor(id)
    expect(inner('progress')).toEqual([{ type: 'progress', now: 'Building the page reader', parts }])
    // It isn't one of the steps.
    expect(done.steps.map((s: any) => s.name)).toEqual(['bash'])
    expect(inner('tool').some((e) => e.name === 'show_progress') || inner('tool.start').some((e) => e.name === 'show_progress')).toBe(false)
    expect(done.parts).toEqual(parts)
    expect((await t.call('GET', `/jobs/${id}`)).body.progress).toMatchObject({ now: 'Building the page reader', parts })
    expect((await saved()).at(-1).parts).toEqual(parts)
  })

  it('an AI that works on without saying so is reminded, and stops being reminded once it does', () => {
    const p = readProgress({ now: 'Building', parts: [{ title: 'One', state: 'doing' }] }, undefined, 1)
    expect([1, 2, 3, 4, 5].map((n) => !!progressNudge(undefined, n))).toEqual([false, false, false, true, false])
    expect([1, 5, 6, 7, 14, 15, 25, 26, 50].map((n) => !!progressNudge(p, n))).toEqual([false, false, true, false, true, false, true, false, true])
    expect(progressNudge(p, 6)).toMatch(/part 1 of 1, "One"/)
    // Several steps at once don't jump over the reminder.
    expect(!!progressNudge(p, 9, 4)).toBe(true)
    expect(!!progressNudge(p, 9, 6)).toBe(false)
    const all = readProgress({ now: 'Testing', parts: [{ title: 'One', state: 'done' }] }, p, 2)
    expect(progressNudge(all, 6)).toMatch(/as they really are/)
    // Only the line changed: the parts stay.
    expect(readProgress({ now: 'Testing', parts: [] }, p, 3).parts).toEqual(p.parts)
    expect(() => readProgress({ parts: [] }, p, 3)).toThrow(/now is empty/)
  })

  /** 29 Dec: "1 of 4 done" for seven minutes, "4 of 4 done" a minute before the reply was there. */
  it('each part is ticked off when the first step of the next one starts, and the last one only with the reply', async () => {
    const parts = ['Reading what changed', 'Testing the earlier findings', 'Checking the new code', 'Writing the report'].map((title, i) => ({ title, state: i ? 'open' : 'doing' }))
    const step = (part: number, about: string) => ({ name: 'bash', input: { about, part, command: 'true' } })
    let id = ''
    const seen: any[] = []
    const look = async () => seen.push((await t!.call('GET', `/jobs/${id}`)).body.progress.parts.map((p: any) => p.state).join(' '))
    t = await startApp({ localCommands: true, model: () => scripted([
      () => ({ calls: [{ name: 'show_progress', input: { now: 'Reading the update', parts } }, step(1, 'Reading the update')] }),
      () => ({ calls: [step(2, 'Testing the first finding'), step(2, 'Testing the second')] }),
      () => ({ calls: [step(3, 'Checking the alerts')] }),
      // A look back at something finished takes no tick away.
      () => ({ calls: [step(1, 'Reading one more file')] }),
      () => ({ calls: [step(4, 'Writing it down')] }),
      () => ({ calls: [{ name: 'show_progress', input: { now: 'Cleaning up', parts: parts.map((p) => ({ ...p, state: 'done' })) } }] }),
      () => ({ text: 'The report is ready.' }),
    ]) })
    id = (await build()).body.jobId
    const done = await t.waitFor(id)
    const states = inner('progress').map((e) => [e.now, e.parts.map((p: any) => p.state).join(' ')])
    expect(states).toEqual([
      ['Reading the update', 'doing open open open'],
      ['Testing the earlier findings', 'done doing open open'],
      ['Checking the new code', 'done done doing open'],
      ['Writing the report', 'done done done doing'],
      ['Cleaning up', 'done done done doing'],
    ])
    expect(done.parts.map((p: any) => p.state)).toEqual(['done', 'done', 'done', 'done'])
    // The number stays between the AI and Rocket.
    expect(JSON.stringify([inner('tool.start'), done.steps])).not.toMatch(/"part"/)
    await look()
    expect(seen).toEqual(['done done done done'])
  })

  it('a part without a list, a wrong number and a skipped part change nothing they should not', () => {
    const p = readProgress({ now: 'Building', parts: [{ title: 'One', state: 'doing' }, { title: 'Two', state: 'open' }, { title: 'Three', state: 'open' }] }, undefined, 1)
    expect(movedOn(undefined, 1, 2)).toBeUndefined()
    for (const n of [0, 1, 4, -1, 1.5, 'x', undefined]) expect(movedOn(p, n, 2)).toBeUndefined()
    // Two was never started, so it isn't ticked off.
    const three = movedOn(p, 3, 2)!
    expect(three.parts.map((x) => x.state)).toEqual(['done', 'open', 'doing'])
    // Going back to it leaves the third open.
    expect(movedOn(three, 2, 3)!.parts.map((x) => x.state)).toEqual(['done', 'doing', 'doing'])
  })

  it('the last part is done when everything asked for is, never before', () => {
    const all = [{ title: 'One', state: 'done' as const }, { title: 'Two', state: 'done' as const }]
    expect(whileWorking(all).map((x) => x.state)).toEqual(['done', 'doing'])
    const on = [{ title: 'One', state: 'done' as const }, { title: 'Two', state: 'doing' as const }]
    expect(whileWorking(on)).toEqual(on)
    expect(atTheEnd(on, true).map((x) => x.state)).toEqual(['done', 'done'])
    expect(atTheEnd(on, false)).toEqual(on)
  })

  it('an AI that ticks off several at once hears that nobody saw it', () => {
    const at = (states: string[], now = 'Working') => readProgress({ now, parts: states.map((state, i) => ({ title: `Part ${i + 1}`, state })) }, undefined, 1)
    expect(progressLine(at(['done', 'done', 'done', 'doing']), at(['done', 'doing', 'open', 'open']))).toMatch(/3 of 4 parts done, on part 4.*ticked off 2 parts at once/)
    expect(progressLine(at(['done', 'doing'], 'Writing tests'), at(['done', 'doing'], 'Testing'))).toMatch(/Are you on another part by now/)
    expect(progressLine(at(['done', 'done', 'doing']), at(['done', 'doing', 'open']))).toBe('The owner sees: "Working", 2 of 3 parts done, on part 3, "Part 3".')
  })

  it('the reminder reaches it once, with its fourth step', async () => {
    const seen: string[] = []
    const look = (i: any) => { seen.push(last(i.messages)); return { calls: [{ name: 'bash', input: { about: 'Looking around', command: 'true' } }] } }
    t = await startApp({ localCommands: true, model: () => scripted([look, look, look, look, look, (i) => { seen.push(last(i.messages)); return { text: 'Done.' } }]) })
    await t.waitFor((await build()).body.jobId)
    expect(seen.map((s) => /can't see where you are/.test(s.split('\n---\n').at(-1)!))).toEqual([false, false, false, false, true, false])
  })

  it('the Plan tab moves along while it works, not only at the end', async () => {
    let go = () => {}
    const hold = new Promise<void>((r) => { go = r })
    const m = scripted([
      () => ({ calls: [{ name: 'milestone_add', input: { title: 'Reader', description: 'Done when a page opens.' } }, { name: 'milestone_status', input: { id: '1', status: 'in_progress' } }] }),
      () => ({ calls: [{ name: 'milestone_status', input: { id: '1', status: 'done', proof: 'opened a page on the simulator' } }] }),
      () => ({ text: 'Done.' }),
    ])
    let n = 0
    t = await startApp({ planSaveMs: 10, model: () => ({ ...m, step: async (i: any) => { if (++n === 2) await hold; return m.step(i) } }) })
    const id = (await build()).body.jobId
    expect(await until(() => inner('plan').length > 0)).toBe(true)
    const plan = async () => JSON.parse(fs.readFileSync(path.join(t!.root, 'bc', 'rocket-data', 'projects', 'demo', 'roadmap.json'), 'utf8')).milestones
    expect(await plan()).toMatchObject([{ title: 'Reader', status: 'in_progress' }])
    go()
    await t.waitFor(id)
    expect(await plan()).toMatchObject([{ title: 'Reader', status: 'done' }])
  })
})

describe('a question while it works', () => {
  /** Holds the AI's second step until the question is in. */
  async function ask(answers: Parameters<typeof scripted>[0], question = 'So what’s left after that') {
    let go = () => {}
    const hold = new Promise<void>((r) => { go = r })
    const m = scripted(answers)
    let n = 0
    t = await startApp({ model: () => ({ ...m, step: async (i: any) => { if (++n === 1) await hold; return m.step(i) } }) })
    const id = (await build()).body.jobId
    await until(() => t!.events.some((e) => e.jobId === id && e.type === 'started'))
    const messageId = randomUUID()
    const s = await t.call('POST', `/jobs/${id}/steer`, { text: question, threadId: 'demo', messageId })
    expect(s.status).toBe(200)
    // A phone that didn't hear back sends it again: it stays one message (the chat below has it once).
    expect((await t.call('POST', `/jobs/${id}/steer`, { text: question, threadId: 'demo', messageId })).status).toBe(200)
    go()
    return { id, messageId, done: await t.waitFor(id) }
  }
  const look = { calls: [{ name: 'list_files', input: {} }] }

  it('is answered in the chat, and the answer stays there', async () => {
    let asked = ''
    const { done, messageId } = await ask([
      () => look,
      (i) => { asked = last(i.messages); expect(asked.split('So what’s left after that')).toHaveLength(2); return { text: 'Three parts are left: reader, translation and export.', ...look } },
      () => ({ text: 'All done.' }),
    ])
    expect(asked).toMatch(/begin your next message with your answer[\s\S]*: So what’s left after that/)
    const [answer] = inner('answer')
    expect(answer).toMatchObject({ text: 'Three parts are left: reader, translation and export.', id: expect.stringMatching(/^[0-9a-f-]{36}$/) })
    const chat = await saved()
    expect(chat.map((m) => [m.role, m.text])).toEqual([
      ['owner', 'Build the whole plan'], ['owner', 'Steering: So what’s left after that'],
      ['assistant', 'Three parts are left: reader, translation and export.'], ['assistant', 'All done.']])
    expect(chat[1].id).toBe(messageId)
    expect(chat[2]).toMatchObject({ id: answer.id, aside: true })
    expect(chat[3].aside).toBeUndefined()
    // Not a second time among the steps.
    expect(done.steps.some((s: any) => s.kind === 'note')).toBe(false)
  })

  it('is not passed over: the AI is told until it answers', async () => {
    const seen: string[] = []
    await ask([
      () => look,
      () => look,
      (i) => { seen.push(last(i.messages)); return { text: 'About half is done.', ...look } },
      (i) => { seen.push(last(i.messages)); return { text: 'All done.' } },
    ])
    expect(seen[0]).toMatch(/has no answer yet/)
    expect(seen[1].split('\n---\n').at(-1)).not.toMatch(/has no answer yet/)
    expect(inner('answer').map((e) => e.text)).toEqual(['About half is done.'])
  })

  it('that arrives with the last words gets its answer, and those words are not lost', async () => {
    const m = scripted([() => ({ text: 'The reader is finished.' }), () => ({ text: 'Yes, that is all of it.' })])
    let hold = async () => {}
    let n = 0
    t = await startApp({ model: () => ({ ...m, step: async (i: any) => { const r = await m.step(i); if (++n === 1) await hold(); return r } }) })
    let id = ''
    hold = async () => { await until(() => !!id); await t!.call('POST', `/jobs/${id}/steer`, { text: 'is that all?', threadId: 'demo' }) }
    id = (await build()).body.jobId
    const done = await t.waitFor(id)
    expect(done.text).toBe('Yes, that is all of it.')
    expect(done.steps).toEqual([{ kind: 'note', text: 'The reader is finished.' }])
  })
})

describe('something slow', () => {
  it('runs in the background while the AI does the next part, and it hears how that ended', async () => {
    const seen: string[] = []
    const commands = quick()
    t = await startApp({ localCommands: true, commands, model: () => scripted([
      () => ({ calls: [{ name: 'bash', input: { about: 'Testing the reader on an iPhone', command: 'echo testing; sleep 0.5; echo 12 tests passed; exit 3', background: true } }] }),
      (i) => { seen.push(last(i.messages)); return { calls: [{ name: 'bash', input: { about: 'Building the translation', command: 'echo translated; sleep 0.7' } }] } },
      (i) => { seen.push(last(i.messages)); return { text: 'Both are finished.' } },
    ]) })
    const done = await t.waitFor((await build()).body.jobId)
    expect(seen[0]).toMatch(/started in the background[\s\S]*testing/)
    // The next part was done before the slow one ended, and then it was told, with what came out.
    expect(seen[1]).toMatch(/translated[\s\S]*"Testing the reader on an iPhone" ended after \d+ seconds?: exit 3[\s\S]*12 tests passed/)
    expect(done.text).toBe('Both are finished.')
  })

  it('shows its mistake at once when it can’t even start', async () => {
    expect(await quick({ startMs: 400 }).run('job', 'nosuchprogram', dir(), { background: true })).toMatch(/^exit 127\n.*nosuchprogram/)
  })

  it('wait comes back when it ends, and says meanwhile what it waits for', async () => {
    const seen: string[] = []
    t = await startApp({ localCommands: true, commands: quick(), model: () => scripted([
      () => ({ calls: [{ name: 'bash', input: { about: 'Testing on an iPhone', command: 'sleep 0.5; echo passed', background: true } }] }),
      () => ({ calls: [{ name: 'wait', input: {} }] }),
      (i) => { seen.push(last(i.messages)); return { text: 'Tested.' } },
    ]) })
    const done = await t.waitFor((await build()).body.jobId)
    expect(inner('tool.start').at(-1)).toMatchObject({ name: 'wait', about: 'Waiting for “Testing on an iPhone”' })
    expect(done.steps.at(-1)).toMatchObject({ name: 'wait', about: 'Waiting for “Testing on an iPhone”' })
    expect(seen[0].split('\n---\n').at(-1)).toMatch(/ended after[\s\S]*exit 0\npassed/)
  })

  it('wait ends early for the owner’s message, when the time is up, when it’s stuck, and with nothing to wait for', async () => {
    const c = quick({ quietMs: 60 })
    expect(await c.wait('job')).toBe('Nothing is running in the background.')
    await c.run('job', 'echo hi; sleep 30', dir(), { background: true, about: 'Testing' })
    expect(await c.wait('job', { waiting: () => true })).toMatch(/owner has sent a message[\s\S]*"Testing", for .*\n?[\s\S]*hi/)
    expect(await c.wait('job', { minutes: 0.001 })).toMatch(/Nothing ended in[\s\S]*Still running: "Testing"/)
    expect(await c.wait('job')).toMatch(/"Testing" has printed nothing for .* doing next to nothing/)
    c.end('job')
    expect(c.going('job')).toEqual([])
    expect(c.news('job')).toEqual([])
  })

  it('still running when the AI stops: it is asked once whether it needs it, and then it ends with the reply', async () => {
    const seen: string[] = []
    const d = dir()
    t = await startApp({ localCommands: true, commands: quick(), model: () => scripted([
      () => ({ calls: [{ name: 'bash', input: { about: 'Serving the app', command: `echo $$ > ${d}/pid; sleep 60`, background: true } }] }),
      () => ({ text: 'It is finished.' }),
      (i) => { seen.push(last(i.messages)); return { text: 'It is finished, and I stopped the server.' } },
    ]) })
    const done = await t.waitFor((await build()).body.jobId)
    expect(seen[0]).toMatch(/still running in the background: "Serving the app"/)
    expect(done.text).toBe('It is finished, and I stopped the server.')
    const pid = Number(fs.readFileSync(path.join(d, 'pid'), 'utf8'))
    expect(await until(() => { try { process.kill(pid, 0); return /^State:\s+Z/m.test(fs.readFileSync(`/proc/${pid}/status`, 'utf8')) } catch { return true } })).toBe(true)
  })
})

describe('how much it carries along', () => {
  it('a model that reads a million words is summed up long before that, and keeps the newest as they were', async () => {
    const big = (i: number): HMessage[] => [{ role: 'assistant', text: `step ${i}` }, { role: 'user', provenance: 'external', text: 'w'.repeat(40_000) }]
    const history = Array.from({ length: 50 }, (_, i) => big(i)).flat()
    const events: HarnessEvent[] = []
    let read = 0
    const model = { ...scripted([]), contextWindow: 1_000_000, step: async (i: any) => {
      if (!i.tools.length) return { text: 'the summary', toolCalls: [], usage: { input: 1, output: 1, cacheRead: 0, cacheWrite: 0 }, finish: 'stop' as const }
      read = i.messages.length
      return { text: 'ok', toolCalls: [], usage: { input: 1, output: 1, cacheRead: 0, cacheWrite: 0 }, finish: 'stop' as const }
    } }
    const tools = [{ name: 'x', description: '', input: {}, write: false }]
    const go = (ceiling?: number) => runTurn({ system: '', protectedParts: [], history: [...history], tools, model, budget: new Budget(0, null), execute: async () => '', onEvent: (e) => events.push(e), ceiling })
    await go(WORKING_ROOM)
    expect(events.some((e) => e.type === 'compacted')).toBe(true)
    // About a seventh of the room stays word for word, not only the last ten.
    expect(read).toBeGreaterThan(10)
    expect(keepNewest(history, WORKING_ROOM)).toBe(read - 1)
    events.length = 0
    await go()
    expect(events.some((e) => e.type === 'compacted')).toBe(false)
  })
})
