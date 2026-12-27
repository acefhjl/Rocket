import { afterEach, describe, expect, it } from 'vitest'
import fs from 'node:fs'
import path from 'node:path'
import type { ModelClient, StepResult } from '../src/ai/harness.js'
import { FINISH_SYSTEM, endingOf, parseFinish } from '../src/features/finish.js'
import { VERSION_SYSTEM } from '../src/features/naming.js'
import { Windows } from '../src/features/windows.js'
import { startApp, money } from './helpers.js'

type Step = { text?: string; calls?: { name: string; input: Record<string, unknown> }[] } | Error
let t: Awaited<ReturnType<typeof startApp>> | undefined
afterEach(() => { t?.close(); t = undefined })

/** One AI for everything a run asks: the work goes by `work`, the "is it finished" question by `checks`. */
function ai(work: Step[], checks: string[] = []) {
  const seen = { asked: [] as string[], messages: [] as any[][], windows: [] as (number | undefined)[] }
  const model = (context?: number): ModelClient => ({
    id: 'fake', price: { input: 3, output: 15, cacheRead: 0.3, cacheWrite: 3.75 }, contextWindow: context,
    async step(input): Promise<StepResult> {
      const usage = { input: 5000, output: 20, cacheRead: 0, cacheWrite: 0 }
      if (input.system.includes(FINISH_SYSTEM)) {
        seen.asked.push((input.messages[0] as any).text)
        return { text: checks.shift() ?? '{"state":"finished"}', toolCalls: [], usage, finish: 'stop' }
      }
      if (input.system.includes(VERSION_SYSTEM)) return { text: 'Files made', toolCalls: [], usage, finish: 'stop' }
      seen.messages.push(structuredClone(input.messages) as any[])
      const s = work.shift() ?? { text: 'All of it is done.' }
      if (s instanceof Error) throw s
      return { text: s.text ?? '', toolCalls: (s.calls ?? []).map((c, k) => ({ id: `c${seen.messages.length}-${k}`, ...c })), usage, finish: s.calls ? 'tool_calls' : 'stop' }
    },
  })
  return { seen, model }
}
const write = (name: string): Step => ({ calls: [{ name: 'write_file', input: { path: name, content: `made ${name}` } }] })
const build = (b: object = {}) => t!.call('POST', '/quick-build', { ...money, slug: 'demo', message: 'Do everything in the plan', ...b })
const saved = async () => (await t!.call('GET', '/threads/demo')).body.messages as any[]

describe('an AI that stops halfway', () => {
  it('is told what is left and goes on, in the same reply', async () => {
    const { seen, model } = ai([write('one.txt'), { text: 'Step one is done. The build is still queued.' }, write('two.txt'), { text: 'Everything is done and checked.' }],
      ['{"state":"unfinished","left":"the second step and the build"}', '{"state":"finished","left":""}'])
    t = await startApp({ model, finishCheck: true })
    const e = await t.waitFor((await build()).body.jobId)
    expect(e).toMatchObject({ type: 'done', text: 'Everything is done and checked.', ending: 'finished' })
    expect(e.left).toBeUndefined()
    // It was told what's still open, in its own chat.
    expect(seen.messages[2].at(-1)).toMatchObject({ role: 'user', text: expect.stringContaining('Still open: the second step and the build') })
    // The check saw what was asked, and what the AI said.
    expect(seen.asked[0]).toContain('Do everything in the plan')
    expect(seen.asked[0]).toContain('still queued')
    // The first "done" isn't lost: it's a note between the steps.
    expect(e.steps).toContainEqual({ kind: 'note', text: 'Step one is done. The build is still queued.' })
    expect((await saved()).at(-1)).toMatchObject({ role: 'assistant', text: 'Everything is done and checked.', ending: 'finished' })
    // The nudge is Rocket's own: never shown or saved as the owner's.
    expect((await saved()).filter((m) => m.role === 'owner')).toHaveLength(1)
  })

  it('that can’t go on ends as "not finished", never as done', async () => {
    const { model } = ai([write('one.txt'), { text: 'The rest is open.' }, { text: 'I can’t do the rest here.' }],
      ['{"state":"unfinished","left":"the Mac build"}', '{"state":"unfinished","left":"the Mac build"}'])
    t = await startApp({ model, finishCheck: true })
    const id = (await build()).body.jobId
    expect(await t.waitFor(id)).toMatchObject({ type: 'done', ending: 'unfinished', left: 'the Mac build', text: 'I can’t do the rest here.' })
    expect((await saved()).at(-1)).toMatchObject({ ending: 'unfinished', left: 'the Mac build' })
    expect((await t.call('GET', `/jobs/${id}`)).body).toMatchObject({ status: 'done', ending: 'unfinished' })
  })

  it('that needs the owner says so', async () => {
    const { model } = ai([write('one.txt'), { text: 'Which color do you want?' }], ['```json\n{"state":"needs_owner","left":"which color to use"}\n```'])
    t = await startApp({ model, finishCheck: true })
    expect(await t.waitFor((await build()).body.jobId)).toMatchObject({ ending: 'needs_owner', left: 'which color to use' })
  })

  it('knows what was added while it worked', async () => {
    const { seen, model } = ai([write('one.txt'), { text: 'Done.' }])
    t = await startApp({ model, finishCheck: true })
    const id = (await build()).body.jobId
    await t.call('POST', `/jobs/${id}/steer`, { text: 'Also make it blue' })
    await t.waitFor(id)
    expect(seen.asked[0]).toContain('Newest request: Also make it blue')
  })

  it('an answer to a question isn’t checked, and claims nothing', async () => {
    const { seen, model } = ai([{ text: 'It is a game.' }])
    t = await startApp({ model, finishCheck: true })
    const e = await t.waitFor((await build({ message: 'What is this?' })).body.jobId)
    expect(seen.asked).toHaveLength(0)
    expect(e.ending).toBeUndefined()
  })

  it('a check that says nothing useful claims nothing', async () => {
    const { seen, model } = ai([write('one.txt'), { text: 'Done.' }], ['no idea', 'really none'])
    t = await startApp({ model, finishCheck: true })
    expect((await t.waitFor((await build()).body.jobId)).ending).toBeUndefined()
    expect(seen.asked).toHaveLength(2)
  })

  it('a run that ran into a limit isn’t finished', () => {
    expect(endingOf('stopped_turns', undefined)).toEqual({ state: 'unfinished' })
    expect(endingOf('paused_cap', undefined)?.state).toBe('needs_owner')
    expect(endingOf('done', undefined)).toBeUndefined()
    expect(parseFinish('{"state":"maybe"}')).toBeUndefined()
  })
})

describe('leaving the app while the AI works, and coming back later', () => {
  it('a run that ended is still there after the computer slept: its end, its count and the model’s real size', async () => {
    const { model } = ai([write('one.txt'), { text: 'All done.' }])
    t = await startApp({ model, finishCheck: true, makeModel: (_c, _id, _p, context) => model(context) })
    const id = (await build({ model: { id: 'astra', context: 872_000 }, threadId: 'chat-1' })).body.jobId
    const e = await t.waitFor(id)
    expect(e).toMatchObject({ contextTokens: 5020, contextWindow: 872_000 })
    await t.coldWake()
    expect((await t.call('GET', `/jobs/${id}`)).body).toMatchObject({ id, status: 'done', text: 'All done.', ending: 'finished', contextTokens: 5020, window: 872_000, threadId: 'chat-1' })
    expect((await t.call('GET', '/jobs/00000000-0000-0000-0000-000000000000')).status).toBe(404)
  })

  it('a run the computer was restarted in is over, and says so', async () => {
    const { model } = ai([])
    t = await startApp({ model })
    const id = '11111111-1111-4111-8111-111111111111', dir = path.join(t.root, 'bc', 'jobs')
    fs.mkdirSync(dir, { recursive: true })
    fs.writeFileSync(path.join(dir, `${id}.json`), JSON.stringify({ id, slug: 'demo', kind: 'quick', status: 'running', title: 'Finish the plan', contextTokens: 400_000 }))
    await t.coldWake()
    const j = (await t.call('GET', `/jobs/${id}`)).body
    expect(j).toMatchObject({ status: 'failed', ending: 'unfinished', contextTokens: 400_000 })
    expect(j.error).toContain('restarted')
    expect((await t.call('GET', '/jobs')).body.jobs).toEqual([])
  })

  it('a deleted app’s runs go with it', async () => {
    const { model } = ai([{ text: 'Hi.' }])
    t = await startApp({ model })
    const id = (await build()).body.jobId
    await t.waitFor(id)
    await t.call('POST', '/projects/delete', { slug: 'demo', chatIds: [] })
    expect((await t.call('GET', `/jobs/${id}`)).status).toBe(404)
    expect(fs.readdirSync(path.join(t.root, 'bc', 'jobs'))).toEqual([])
  })
})

describe('how much the AI’s model reads', () => {
  const asked: (number | undefined)[] = []
  const start = async (work: Step[], extra: object = {}) => {
    asked.length = 0
    const { seen, model } = ai(work)
    t = await startApp({ model, makeModel: (_c, _id, _p, context) => { asked.push(context); return model(context) }, ...extra })
    return seen
  }

  it('is looked up when the phone doesn’t say it, and remembered after that', async () => {
    let lists = 0
    await start([{ text: 'a' }, { text: 'b' }], { fetchModels: async () => { lists++; return { data: [{ id: 'astra', context_length: 872_000 }] } } })
    expect(await t!.waitFor((await build({ model: { id: 'astra' } })).body.jobId)).toMatchObject({ contextWindow: 872_000 })
    expect(asked).toEqual([872_000])
    await t!.coldWake()
    expect(await t!.waitFor((await build({ model: { id: 'astra' } })).body.jobId)).toMatchObject({ contextWindow: 872_000 })
    expect(lists).toBe(1)
  })

  it('is never made up', async () => {
    await start([{ text: 'a' }], { fetchModels: async () => { throw new Error('down') } })
    const e = await t!.waitFor((await build({ model: { id: 'astra' } })).body.jobId)
    expect(e.type).toBe('done')
    expect(e).not.toHaveProperty('contextWindow')
    expect(asked).toEqual([undefined])
  })

  it('a chat the service finds too long is summed up, and the run goes on', async () => {
    const seen = await start([...Array.from({ length: 12 }, (_, k) => write(`f${k}.txt`)), Object.assign(new Error('This model\'s maximum context length is 90000 tokens.'), { statusCode: 400 }), { text: 'the summary' }, { text: 'Finished anyway.' }])
    const e = await t!.waitFor((await build({ model: { id: 'astra' } })).body.jobId)
    expect(e).toMatchObject({ type: 'done', text: 'Finished anyway.' })
    expect(seen.messages.at(-1)![0].text).toContain('the summary')
    // From now on that's what it reads, whatever a list says.
    await t!.waitFor((await build({ model: { id: 'astra', context: 872_000 } })).body.jobId)
    expect(asked.at(-1)).toBe(90_000)
  })

  it('a list that leaves it out this time doesn’t take it away', () => {
    const w = new Windows(path.join(fs.mkdtempSync('/tmp/win-'), 'windows.json'))
    const c = { id: 'fly-1' }
    w.list(c, { data: [{ id: 'astra', context_length: 872_000 }, { id: 'other' }] })
    expect(w.list(c, { object: 'list', data: [{ id: 'astra' }, { id: 'other' }] })).toEqual({ object: 'list', data: [{ id: 'astra', context_length: 872_000 }, { id: 'other' }] })
    expect(w.of({ id: 'fly-2' }, 'astra')).toBeUndefined()
    expect(w.list(c, { error: 'no key' })).toEqual({ error: 'no key' })
  })
})

describe('summing up a chat', () => {
  it('keeps what the AI read and did', async () => {
    const work: Step[] = [...Array.from({ length: 12 }, (_, k) => write(`f${k}.txt`)), { text: 'First part is in.' }, { text: 'chat summed up' }, { text: 'work summed up: f0 to f11 were made' }, { text: 'Second.' }, { text: 'Third.' }]
    const { seen, model } = ai(work)
    t = await startApp({ model })
    await t.waitFor((await build({ threadId: 'chat-1', message: 'Make the files' })).body.jobId)
    const said = [{ role: 'user', content: 'Make the files' }, { role: 'assistant', content: 'First part is in.' }]
    const c = await t.call('POST', '/chats/compact', { ...money, slug: 'demo', threadId: 'chat-1', throughId: 'm2', history: said })
    expect(c.body.summary).toBe('chat summed up')
    expect(c.body.tokens).toBeGreaterThan(0)
    const summary = { role: 'user', content: `Summary of the earlier part of this chat (drafted by the assistant):\n${c.body.summary}` }
    await t.waitFor((await build({ threadId: 'chat-1', message: 'Go on', history: [summary] })).body.jobId)
    expect(JSON.stringify(seen.messages.at(-1))).toContain('f0 to f11 were made')
    expect(JSON.stringify(seen.messages.at(-1))).toContain('f11.txt')
    // And at the message after that.
    await t.waitFor((await build({ threadId: 'chat-1', message: 'And on', history: [summary, { role: 'user', content: 'Go on' }, { role: 'assistant', content: 'Second.' }] })).body.jobId)
    expect(JSON.stringify(seen.messages.at(-1))).toContain('f0 to f11 were made')
  })
})
