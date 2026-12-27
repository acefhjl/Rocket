import { describe, it, expect } from 'vitest'
import { startApp, scripted, money } from './helpers.js'
import { TITLE_SYSTEM, titleText } from '../src/features/naming.js'
import type { ModelClient } from '../src/ai/harness.js'

type Answer = (text: string, n: number) => string | Promise<string>
const usage = { input: 100, output: 20, cacheRead: 0, cacheWrite: 0 }

/** Title questions get `title`; everything else follows the script. */
function titler(title: Answer, build: () => ModelClient = () => scripted([])): () => ModelClient {
  let n = 0
  return () => {
    const b = build()
    return { ...b, async step(i) {
      if (i.system !== TITLE_SYSTEM) return b.step(i)
      return { text: await title(i.messages.map((m) => (m as any).text).join('\n'), ++n), toolCalls: [], usage, finish: 'stop' }
    } }
  }
}
const history = [
  { role: 'user', content: 'The file picker is broken' },
  { role: 'assistant', content: 'Fixed a race in Retold-3.ipa. Red, Blue and Yellow can be added.' },
]
const YELLOW = 'Adds now. Can move in red and blue not yellow (just can move in place) Now what.'

describe('what a run is working on (27 Dec: the top of the chat and the line over the steps never changed)', () => {
  it('each request gets its own title while it runs, and the reply keeps it', async () => {
    let asked = '', go = () => {}
    const wait = new Promise<void>((r) => { go = r })
    const slow = () => { const m = scripted([() => ({ text: 'Yellow moves now.' })]); return { ...m, step: async (i: any) => { await wait; return m.step(i) } } }
    const t = await startApp({ titles: true, model: titler((text) => { asked = text; return '**Fix movement in Yellow.**' }, slow) })
    const q = await t.call('POST', '/quick-build', { slug: 'demo', threadId: 'demo', message: YELLOW, history, ...money })
    await expect.poll(() => t.events.find((e) => e.type === 'titled')).toMatchObject({ jobId: q.body.jobId, slug: 'demo', title: 'Fix movement in Yellow' })
    // It knows what came before, and which message is the new one.
    expect(asked).toContain('Retold-3.ipa')
    expect(asked).toContain(`Owner, newest message: ${YELLOW}`)
    // A phone that was closed reads it back.
    expect((await t.call('GET', '/jobs')).body.jobs[0].title).toBe('Fix movement in Yellow')
    expect((await t.call('GET', `/jobs/${q.body.jobId}`)).body.title).toBe('Fix movement in Yellow')
    go()
    expect((await t.waitFor(q.body.jobId)).title).toBe('Fix movement in Yellow')
    const saved = (await t.call('GET', '/threads/demo')).body.messages
    expect(saved.at(-1)).toMatchObject({ role: 'assistant', title: 'Fix movement in Yellow' })

    const next = await t.call('POST', '/plan', { slug: 'demo', threadId: 'demo', message: 'plan the menus', ...money })
    expect((await t.waitFor(next.body.jobId)).title).toBe('Fix movement in Yellow')
    expect(asked).toContain('plan the menus')
    t.close()
  })

  it('a message sent while it works can change the title; the late answer to the first one is dropped', async () => {
    let go = () => {}, first = () => {}
    const wait = new Promise<void>((r) => { go = r }), late = new Promise<void>((r) => { first = r })
    const slow = () => { const m = scripted([]); return { ...m, step: async (i: any) => { await wait; return m.step(i) } } }
    const t = await startApp({ titles: true, model: titler(async (text, n) => { if (n === 1) { await late; return 'Fix movement in Yellow' } return /green/.test(text) ? 'Make the buttons green' : 'Wrong' }, slow) })
    const q = await t.call('POST', '/quick-build', { slug: 'demo', threadId: 'demo', message: YELLOW, ...money })
    await t.call('POST', `/jobs/${q.body.jobId}/steer`, { text: 'forget that, make the buttons green' })
    await expect.poll(() => t.events.filter((e) => e.type === 'titled').map((e) => e.title)).toEqual(['Make the buttons green'])
    first()
    await new Promise((r) => setTimeout(r, 30))
    go()
    expect((await t.waitFor(q.body.jobId)).title).toBe('Make the buttons green')
    t.close()
  })

  it('no title, or a slow one, never holds up or breaks the reply', async () => {
    for (const title of [() => "I'm sorry, but I can't write a title for that message because it isn't clear to me.", () => { throw new Error('busy') }, () => new Promise<string>(() => {})] as Answer[]) {
      const t = await startApp({ titles: true, titleWaitMs: 50, model: titler(title, () => scripted([() => ({ text: 'Yellow moves now.' })])) })
      const q = await t.call('POST', '/quick-build', { slug: 'demo', threadId: 'demo', message: YELLOW, ...money })
      const done = await t.waitFor(q.body.jobId)
      expect(done).toMatchObject({ type: 'done', text: 'Yellow moves now.' })
      expect(done.title).toBeUndefined()
      t.close()
    }
  })

  it('only the end of a long chat is sent', () => {
    const long = Array.from({ length: 30 }, (_, i) => ({ role: 'user' as const, text: `message ${i} ${'x'.repeat(5000)}` }))
    const text = titleText(long, 'Retold')
    expect(text).toContain('Retold')
    expect(text).toContain('message 29')
    expect(text).not.toContain('message 20 ')
    expect(text.length).toBeLessThan(16_000)
  })
})
