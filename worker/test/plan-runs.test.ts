import { describe, it, expect } from 'vitest'
import fs from 'node:fs'
import path from 'node:path'
import { randomUUID } from 'node:crypto'
import { startApp, scripted, show, money } from './helpers.js'

/**
 * 27 Dec: runs from the Plan tab took a message sent while they worked, saved it in the chat, and never read it; and a
 * check that hung held them, Stop included, for 20 minutes.
 */
const alive = (pid: number) => { try { process.kill(pid, 0); return !/^State:\s+Z/m.test(fs.readFileSync(`/proc/${pid}/status`, 'utf8')) } catch { return false } }
const until = async (f: () => boolean, ms = 5000) => { const end = Date.now() + ms; while (!f() && Date.now() < end) await new Promise((r) => setTimeout(r, 20)); return f() }
const checklist = '- [ ] 1. Bigger title\n  - Changes: index.html\n  - Check: npm run build\n'
const packageWith = (build: string) => ({ name: 'write_file', input: { path: 'package.json', content: JSON.stringify({ name: 'demo', scripts: { build } }) } })

/** A milestone with its checklist written; `writing` holds the run that writes it. */
async function planned(work: Parameters<typeof scripted>[0], seen: string[] = [], writing?: Promise<void>) {
  let n = 0
  const t = await startApp({ localCommands: true, model: () => {
    n++
    if (n === 1) return scripted([() => ({ calls: [{ name: 'milestone_add', input: { title: 'Big title', description: 'Done when the title is big.' } }] })])
    if (n === 2) {
      const m = scripted([() => ({ calls: [{ name: 'checklist_write', input: { content: checklist } }] }), () => ({ text: 'Here is the short checklist.' })])
      return { ...m, step: async (i: any, ...rest: any[]) => { await writing; return (m as any).step(i, ...rest) } }
    }
    return scripted(work, seen)
  } })
  await t.waitFor((await t.call('POST', '/plan', { slug: 'demo', message: 'plan', ...money })).body.jobId)
  const id = JSON.parse(show(t.dataBare, 'HEAD:projects/demo/roadmap.json')).milestones[0].id as string
  const play = (await t.call('POST', '/milestones/play', { slug: 'demo', id, mode: 'quick', ...money })).body.jobId as string
  return { t, id, play }
}

describe('a message sent while a run from the Plan tab works', () => {
  it('goes back to the phone when that run has no ear for it, and is sent again', async () => {
    let go: () => void = () => {}
    const { t, play } = await planned([], [], new Promise<void>((r) => { go = r }))
    const messageId = randomUUID()
    const s = await t.call('POST', `/jobs/${play}/steer`, { text: 'in green please', threadId: 'demo', messageId })
    expect(s.status).toBe(200)
    go()
    expect((await t.waitFor(play)).unread).toEqual([messageId])
    // Read back later too (the phone was asleep), without the message's photos in it.
    const job = (await t.call('GET', `/jobs/${play}`)).body
    expect(job.unread).toEqual([messageId])
    expect(job.inbox).toBeUndefined()
    t.close()
  })

  it('is read by the AI while it builds the items', async () => {
    let step = 0
    let told = ''
    const { t, id, play } = await planned([
      () => ({ calls: [packageWith('echo $$ > started; while [ ! -f go ]; do sleep 0.05; done; [ -f second ]'), { name: 'write_file', input: { path: 'index.html', content: '<h1>Big</h1>\n' } }] }),
      () => ({ text: 'Bigger.' }),
      (i: any) => { step++; told = i.messages.filter((m: any) => m.role === 'user').map((m: any) => m.text).join('\n'); return { calls: [{ name: 'write_file', input: { path: 'second', content: 'x' } }] } },
      () => ({ text: 'Bigger and green.' }),
    ])
    await t.waitFor(play)
    const run = (await t.call('POST', '/milestones/quick-build', { slug: 'demo', id, autoRun: true, ...money })).body.jobId
    const at = (f: string) => path.join(t.root, 'bc', 'projects', 'demo', f)
    expect(await until(() => fs.existsSync(at('started')))).toBe(true)
    await t.call('POST', `/jobs/${run}/steer`, { text: 'in green please', threadId: 'demo', messageId: randomUUID() })
    fs.writeFileSync(at('go'), '')
    const done = await t.waitFor(run)
    expect(done.status).toBe('passed')
    expect(done.unread).toBeUndefined()
    expect(step).toBe(1)
    expect(told).toContain('in green please')
    t.close()
  })
})

it('Stop ends a check that hangs, at once', async () => {
  const { t, id, play } = await planned([() => ({ calls: [packageWith('echo $$ > pid; sleep 60')] }), () => ({ text: 'Bigger.' })])
  await t.waitFor(play)
  const run = (await t.call('POST', '/milestones/quick-build', { slug: 'demo', id, autoRun: false, ...money })).body.jobId
  const file = path.join(t.root, 'bc', 'projects', 'demo', 'pid')
  expect(await until(() => fs.existsSync(file) && fs.readFileSync(file, 'utf8').trim().length > 0)).toBe(true)
  const pid = Number(fs.readFileSync(file, 'utf8'))
  await t.call('POST', `/jobs/${run}/steer`, { text: 'never mind', threadId: 'demo', messageId: randomUUID() })
  await t.call('POST', `/jobs/${run}/stop`)
  const end = await t.waitFor(run)
  // They ended it, so nothing is sent again by itself.
  expect(end.unread).toBeUndefined()
  expect(await until(() => !alive(pid))).toBe(true)
  t.close()
})
