import { describe, it, expect, afterEach } from 'vitest'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'
import { startApp, scripted, money, env } from './helpers.js'
import { Vault, cleanValue } from '../src/features/vault.js'
import { hide, holds, know } from '../src/security/known.js'
import { scrub } from '../src/security/scrub.js'
import { quickBuild } from '../src/runner.js'
import { FileTools } from '../src/ai/tools.js'

type App = Awaited<ReturnType<typeof startApp>>
let open: App[] = []
const start = async (o: Parameters<typeof startApp>[0]) => { const t = await startApp({ localCommands: true, ...o }); open.push(t); return t }
afterEach(async () => { for (const t of open) { await t.call('POST', '/data/wipe', { confirm: 'DELETE' }); t.close() } open = [] })

const until = async <T>(what: () => T | undefined | false | Promise<T | undefined | false>, name: string): Promise<T> => {
  for (let k = 0; k < 500; k++) { const x = await what(); if (x) return x; await new Promise((r) => setTimeout(r, 15)) }
  throw new Error(`never: ${name}`)
}
const box = (t: App, n = 1) => until(() => { const all = t.events.filter((e) => e.type === 'needs_secret'); return all.length >= n && all[n - 1] }, 'a box')
const last = (i: { messages: any[] }) => String(i.messages.findLast((m) => m.role === 'tool')?.result ?? '')
const ask = (more: object = {}) => ({ name: 'ask_secret', input: { name: 'TELEGRAM_BOT_TOKEN', label: 'Telegram bot token', why: 'So your bot can send the match results.', ...more } })
const bash = (command: string, more: object = {}) => ({ name: 'bash', input: { about: 'Trying it', part: 0, command, ...more } })
const VALUE = 'correct horse #42 staple'
/** Every file under a folder, as text. */
const everything = (dir: string): string => fs.readdirSync(dir, { withFileTypes: true }).map((e) => {
  const f = path.join(dir, e.name)
  return e.isDirectory() ? everything(f) : e.isFile() && e.name !== 'vault.json' ? fs.readFileSync(f, 'latin1') : ''
}).join('\n')

describe('The vault: the AI asks, the box pops up in the chat, and it is kept', () => {
  it('asks once, uses the value by its name, and never reads it', async () => {
    const seen: string[] = [], got: string[] = [], tools: string[][] = []
    const t = await start({ model: () => scripted([
      (i) => { if (i.tools.length) tools.push(i.tools.map((x) => x.name)); return { calls: [ask({ where: 'https://t.me/BotFather' })] } },
      (i) => { got.push(last(i)); return { calls: [bash('echo "it is $TELEGRAM_BOT_TOKEN"; printf %s "$TELEGRAM_BOT_TOKEN" | base64; test "$TELEGRAM_BOT_TOKEN" = "correct horse #42 staple" && echo right')] } },
      (i) => { got.push(last(i)); return { calls: [bash('env | grep -c TELEGRAM')] } },
      (i) => { got.push(last(i)); return { text: `Your bot works with ${VALUE}.` } },
    ], seen) })
    const q = await t.call('POST', '/quick-build', { slug: 'demo', message: 'connect my telegram bot', ...money })
    const e = await box(t)
    expect(tools[0]).toContain('ask_secret')
    // The phone draws the box from this, also after it was closed.
    const state = (await t.call('GET', '/vault')).body
    expect(state.items).toEqual([])
    expect(state.asks).toMatchObject([{ id: e.requestId, slug: 'demo', threadId: 'demo', name: 'TELEGRAM_BOT_TOKEN', label: 'Telegram bot token', why: 'So your bot can send the match results.', where: 'https://t.me/BotFather', kind: 'secret' }])
    const job = (await t.call('GET', `/jobs/${q.body.jobId}`)).body
    expect(job.waiting).toMatchObject({ requestId: e.requestId, action: 'Telegram bot token', secret: true })
    expect(job.waiting.actionHash).toBeUndefined()

    expect((await t.call('POST', `/vault/asks/${e.requestId}`, { value: '   ' })).status).toBe(400)
    expect((await t.call('POST', `/vault/asks/${e.requestId}`, { value: ` ${VALUE}\n` })).body).toEqual({ ok: true, running: true })
    const done = await t.waitFor(q.body.jobId)
    expect(done.type).toBe('done')
    expect(got[0]).toContain('$TELEGRAM_BOT_TOKEN')
    expect(got[1]).toContain('right')
    expect(got[1]).toContain('it is [vault: TELEGRAM_BOT_TOKEN]')
    // Only a command that names it gets it.
    expect(got[2]).toMatch(/exit 1\n0/)
    // Nothing that's read, said or kept holds it: only the vault's own file does, and only Rocket's user can open that.
    const b64 = Buffer.from(VALUE).toString('base64').slice(0, -2)
    for (const text of [JSON.stringify(seen), JSON.stringify(got), JSON.stringify(t.events), JSON.stringify((await t.call('GET', `/jobs/${q.body.jobId}`)).body), JSON.stringify((await t.call('GET', '/vault')).body), everything(path.join(t.root, 'bc'))]) {
      expect(text).not.toContain(VALUE)
      expect(text).not.toContain(b64)
    }
    expect(done.text).toBe('Your bot works with [vault: TELEGRAM_BOT_TOKEN].')
    expect(fs.statSync(path.join(t.root, 'bc', 'vault.json')).mode & 0o777).toBe(0o600)
    expect((await t.call('GET', '/vault')).body).toMatchObject({ asks: [], items: [{ name: 'TELEGRAM_BOT_TOKEN', label: 'Telegram bot token', kind: 'secret' }] })
  })

  it('the next chat has it already, also after this computer started again', async () => {
    const seen: string[] = [], got: string[] = []
    let turns: Parameters<typeof scripted>[0] = [() => ({ calls: [ask()] }), () => ({ text: 'Done.' })]
    const t = await start({ model: () => scripted(turns, seen) })
    const q = await t.call('POST', '/quick-build', { slug: 'demo', message: 'connect my bot', ...money })
    await t.call('POST', `/vault/asks/${(await box(t)).requestId}`, { value: VALUE })
    await t.waitFor(q.body.jobId)
    await t.coldWake()
    seen.length = 0
    turns = [
      () => ({ calls: [ask(), bash('node -e "console.log(process.env.TELEGRAM_BOT_TOKEN.length)"', { secrets: ['TELEGRAM_BOT_TOKEN'] })] }),
      (i) => { got.push(...i.messages.filter((m: any) => m.role === 'tool').slice(-2).map((m: any) => m.result)); return { text: 'Done.' } },
    ]
    const q2 = await t.call('POST', '/quick-build', { slug: 'demo', message: 'send a test message', ...money })
    await t.waitFor(q2.body.jobId)
    expect(seen[0]).toContain('- $TELEGRAM_BOT_TOKEN: Telegram bot token')
    expect(got[0]).toContain('already has this')
    expect(got[1]).toContain(String(VALUE.length))
    expect(t.events.filter((e) => e.type === 'needs_secret')).toHaveLength(1)
  })

  it('a sign-in has a user name and a password, and the way it goes over the web is hidden too', async () => {
    const got: string[] = []
    const t = await start({ model: () => scripted([
      () => ({ calls: [{ name: 'ask_secret', input: { name: 'club site', label: 'Club website sign-in', why: 'To read the fixtures.', login: true, site: 'https://club.example/login' } }] }),
      () => ({ calls: [bash('echo "$CLUB_SITE_USERNAME"; printf %s "$CLUB_SITE_USERNAME:$CLUB_SITE_PASSWORD" | base64')] }),
      (i) => { got.push(last(i)); return { text: 'Done.' } },
    ]) })
    const q = await t.call('POST', '/quick-build', { slug: 'demo', message: 'read the fixtures', ...money })
    const id = (await box(t)).requestId
    expect((await t.call('POST', `/vault/asks/${id}`, { value: 'Tr0ub4dor&3' })).status).toBe(400)
    await t.call('POST', `/vault/asks/${id}`, { value: 'Tr0ub4dor&3', user: 'coach' })
    await t.waitFor(q.body.jobId)
    expect(got[0]).toContain('coach')
    expect(got[0]).toContain('[vault: CLUB_SITE_PASSWORD]')
    expect(got[0]).not.toContain(Buffer.from('coach:Tr0ub4dor&3').toString('base64').replace(/=+$/, ''))
    expect((await t.call('GET', '/vault')).body.items).toMatchObject([{ name: 'CLUB_SITE', kind: 'login', site: 'club.example', user: 'coach' }])
  })

  it('"Not now" and no answer let the AI go on; what is filled in later reaches it', async () => {
    const got: string[] = []
    let go = () => {}
    const filled = new Promise<void>((r) => { go = r })
    const t = await start({ secretWaitMs: 150, model: () => {
      const s = scripted([
        () => ({ calls: [ask({ name: 'MAPS_KEY', label: 'Maps key' })] }),
        (i) => { got.push(last(i)); return { calls: [ask()] } },
        (i) => { got.push(last(i)); return { calls: [bash('echo other work')] } },
        (i) => { got.push(i.messages.at(-1).text ?? ''); return { text: 'Done.' } },
      ])
      let n = 0
      return { ...s, step: async (i) => { if (++n === 3) await filled; return s.step(i) } }
    } })
    const q = await t.call('POST', '/quick-build', { slug: 'demo', message: 'connect everything', ...money })
    const first = await box(t)
    expect((await t.call('POST', `/vault/asks/${first.requestId}`, { skip: true })).body).toEqual({ ok: true, running: true })
    const second = await box(t, 2)
    await until(() => t.events.some((e) => e.type === 'secret_answered' && e.requestId === second.requestId), 'the wait to end')
    // The box is still there, and filling it in is told at the next step.
    expect((await t.call('GET', '/vault')).body.asks).toHaveLength(1)
    expect((await t.call('POST', `/vault/asks/${second.requestId}`, { value: VALUE })).body.running).toBe(true)
    go()
    await t.waitFor(q.body.jobId)
    expect(got[0]).toContain('Not now')
    expect(got[1]).toContain('Not filled in yet')
    expect(got[2]).toContain('has now filled in "Telegram bot token"')
  })

  it('a box outlives its run: filled in afterwards, the phone knows to send the AI on', async () => {
    const t = await start({ secretWaitMs: 60, model: () => scripted([() => ({ calls: [ask()] }), () => ({ text: 'It waits for your Telegram bot token.' })]) })
    const q = await t.call('POST', '/quick-build', { slug: 'demo', message: 'connect my bot', ...money })
    const id = (await box(t)).requestId
    await t.waitFor(q.body.jobId)
    await t.coldWake()
    expect((await t.call('GET', '/vault')).body.asks).toHaveLength(1)
    expect((await t.call('POST', `/vault/asks/${id}`, { value: VALUE })).body).toEqual({ ok: true, running: false })
    expect((await t.call('POST', `/vault/asks/${id}`, { value: VALUE })).status).toBe(409)
  })

  it('a box filled in after the AI read its last news, while the work is being saved, is not lost: the phone hears to go on', async () => {
    const t = await start({ secretWaitMs: 60, model: () => scripted([() => ({ calls: [ask()] }), () => ({ calls: [bash('echo "go()" > bot.js')] }), () => ({ text: 'It waits for your Telegram bot token.' })]) })
    // The repository takes a moment to store the new version.
    const storing = path.join(t.root, 'storing')
    fs.writeFileSync(path.join(t.root, 'me', 'rocket-p-demo.git', 'hooks', 'pre-receive'), `#!/bin/sh\ntouch ${storing}\nsleep 1\n`, { mode: 0o755 })
    const q = await t.call('POST', '/quick-build', { slug: 'demo', message: 'connect my bot', ...money })
    const id = (await box(t)).requestId
    await until(() => fs.existsSync(storing), 'the save')
    expect((await t.call('POST', `/vault/asks/${id}`, { value: VALUE })).body.running).toBe(true)
    await t.waitFor(q.body.jobId)
    const e = await until(() => t.events.find((x) => x.type === 'vault' && x.goOn), 'the word to go on')
    expect(e.goOn).toEqual({ slug: 'demo', threadId: 'demo', label: 'Telegram bot token' })
    expect(e.items).toHaveLength(1)
    expect(t.events.indexOf(e)).toBeGreaterThan(t.events.findIndex((x) => x.type === 'done'))
  })

  it('a message from the owner comes first, and a code that works one time is never kept', async () => {
    const got: string[] = []
    const t = await start({ model: () => scripted([
      () => ({ calls: [ask()] }),
      (i) => { got.push(last(i)); return { text: 'It is for the bot.', calls: [ask({ name: 'LOGIN_CODE', label: 'The code from your text message', once: true })] } },
      () => ({ calls: [bash('test "$LOGIN_CODE" = 483920 && echo right')] }),
      (i) => { got.push(last(i)); return { text: 'Done.' } },
    ]) })
    const q = await t.call('POST', '/quick-build', { slug: 'demo', message: 'connect my bot', ...money })
    await box(t)
    await t.call('POST', `/jobs/${q.body.jobId}/steer`, { text: 'what is that for?' })
    const code = await box(t, 2)
    await t.call('POST', `/vault/asks/${code.requestId}`, { value: '483920' })
    await t.waitFor(q.body.jobId)
    expect(got[0]).toContain('answer it first')
    expect(got[1]).toContain('right')
    const s = (await t.call('GET', '/vault')).body
    expect(s.items).toEqual([])
    expect(s.asks.map((a: any) => a.name)).toEqual(['TELEGRAM_BOT_TOKEN'])
    expect(fs.readFileSync(path.join(t.root, 'bc', 'vault.json'), 'utf8')).not.toContain('483920')
  })

  it('is not offered to a plan or a sub-agent', async () => {
    const offered: string[][] = []
    const t = await start({ model: () => scripted([
      (i) => { offered.push(i.tools.map((x) => x.name)); return { calls: [{ name: 'agent', input: { task: 'look around' } }] } },
      (i) => { offered.push(i.tools.map((x) => x.name)); return { text: 'Looked.' } },
      () => ({ text: 'Done.' }),
    ]) })
    const q = await t.call('POST', '/quick-build', { slug: 'demo', message: 'look around', ...money })
    await t.waitFor(q.body.jobId)
    expect(offered[0]).toContain('ask_secret')
    expect(offered[1]).toContain('bash')
    expect(offered[1]).not.toContain('ask_secret')
    offered.length = 0
    const plan = await t.call('POST', '/quick-build', { slug: 'demo', message: 'look around', planOnly: true, ...money })
    await t.waitFor(plan.body.jobId)
    expect(offered[0]).not.toContain('ask_secret')
  })
})

describe('The Vault page', () => {
  it('adds, replaces and deletes, never gives a value back, and "Delete all my data" empties it', async () => {
    const t = await start({ model: () => scripted([]) })
    expect((await t.call('POST', '/vault/items', { label: 'Weather key', value: 'wx-81-ab-93-cd' })).status).toBe(200)
    expect((await t.call('POST', '/vault/items', { label: 'Weather key', value: 'wx-second-one-77' })).status).toBe(200)
    expect((await t.call('POST', '/vault/items', { label: 'Path', value: 'zzz-1234-zzz' })).status).toBe(200)
    const names = (await t.call('GET', '/vault')).body.items.map((i: any) => i.name)
    expect(names).toEqual(['PATH_2', 'WEATHER_KEY', 'WEATHER_KEY_2'])
    expect((await t.call('PUT', '/vault/items/WEATHER_KEY', { value: 'wx-newer-55-one' })).status).toBe(200)
    expect(JSON.stringify((await t.call('GET', '/vault')).body)).not.toMatch(/wx-/)
    expect((await t.call('PUT', '/vault/items/NOPE_KEY', { value: 'x-1234567' })).status).toBe(404)
    expect((await t.call('DELETE', '/vault/items/WEATHER_KEY')).status).toBe(200)
    expect((await t.call('GET', '/vault')).body.items).toHaveLength(2)
    // Every phone hears of it, without the values.
    expect(t.events.filter((e) => e.type === 'vault').at(-1).items).toHaveLength(2)
    expect(JSON.stringify(t.events)).not.toMatch(/wx-/)
    await t.call('POST', '/data/wipe', { confirm: 'DELETE' })
    expect(fs.existsSync(path.join(t.root, 'bc', 'vault.json'))).toBe(false)
    expect((await t.call('GET', '/vault')).body).toEqual({ items: [], asks: [] })
  })

  it('a computer without commands of its own has no vault', async () => {
    const t = await startApp({ model: () => scripted([]) })
    expect((await t.call('GET', '/vault')).status).toBe(503)
    t.close()
  })
})

describe('A saved value stays out of GitHub', () => {
  it('a file with it in is left out of the version, and the reply says so', async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'keep-'))
    const g = (...a: string[]) => execFileSync('git', a, { cwd: dir, env }).toString()
    g('init', '-q', '-b', 'main'); fs.writeFileSync(path.join(dir, 'old.js'), 'let a = 1\n'); g('add', '-A'); g('commit', '-qm', 'start')
    const mine = {}
    know(mine, [{ name: 'MAPS_KEY', value: 'mk-9f8e-7d6c-5b4a' }])
    const run = async (did: () => void, reply: string) => quickBuild({
      projectDir: dir, message: 'x', history: [], rules: '', projectNotes: '', budget: { reserve: () => true, settle: () => {} } as any, askFirst: false, approve: async () => true, onEvent: () => {}, onLedger: () => {}, bashTools: true,
      runCommand: async () => { did(); return 'exit 0' }, model: scripted([() => ({ calls: [bash('true')] }), () => ({ text: reply })]),
    })
    const r = await run(() => {
      fs.writeFileSync(path.join(dir, 'config.js'), "export const key = 'mk-9f8e-7d6c-5b4a'\n")
      fs.writeFileSync(path.join(dir, 'app.js'), 'export const a = 2\n')
      fs.writeFileSync(path.join(dir, 'old.js'), "let a = 'mk-9f8e-7d6c-5b4a'\n")
    }, 'The map is in.')
    expect(r.commitSha).toBeTruthy()
    expect(r.text).toBe('The map is in.\n\nRocket kept config.js and old.js on its own computer and out of GitHub, because something from your vault is written in them.')
    expect(g('log', '-p', '--all')).not.toContain('mk-9f8e')
    expect(g('show', 'HEAD:app.js')).toContain('a = 2')
    expect(fs.readFileSync(path.join(dir, 'config.js'), 'utf8')).toContain('mk-9f8e')
    // Nothing else changed: no empty version, no failure.
    expect((await run(() => {}, 'Nothing to do.')).commitSha).toBeUndefined()
    know(mine, [])
  })

  it('publishing an app with a key inside asks first, once', async () => {
    const page = { files: [{ path: 'index.html', b64: Buffer.from('<script>const k="wk-1234-abcd-5678"</script>').toString('base64') }], built: true }
    const { bareRepo } = await import('./helpers.js')
    const t = await start({ model: () => scripted([]), previews: { url: () => null, ensure: async () => ({ url: '', created: false }), sync: async () => {}, run: async () => '', pause: async () => {}, exportSite: async () => page } as any })
    bareRepo(t.root, 'me', 'me.github.io', { 'README.md': 'site' })
    await t.call('POST', '/vault/items', { label: 'Weather key', value: 'wk-1234-abcd-5678' })
    const publish = async (approve?: boolean) => {
      const from = t.events.length
      const q = await t.call('POST', '/projects/demo/publish')
      if (approve !== undefined) {
        const e = await until(() => t.events.slice(from).find((x) => x.type === 'needs_answer'), 'the question')
        expect(e.action.input.command).toContain('“Weather key”')
        await t.call('POST', `/approvals/${e.requestId}`, { approve, actionHash: e.actionHash })
      }
      return t.waitFor(q.body.jobId)
    }
    const no = await publish(false)
    expect(no.type).toBe('failed')
    expect(no.message).toContain('Weather key')
    expect((await publish(true)).type).toBe('done')
    expect((await publish()).type).toBe('done')
  })
})

describe('What counts as a saved value', () => {
  const mine = {}
  afterEach(() => know(mine, []))

  it('hides the value however it is written, and leaves ordinary words alone', () => {
    know(mine, [{ name: 'A_KEY', value: 'p@ss/w0rd+x=9' }, { name: 'WEAK', value: 'sunshine' }, { name: 'PIN', value: '1234' }, { name: 'SHORT', value: 'hunter2' }, { name: 'PEM_KEY', value: '-----BEGIN KEY-----\nMIIEvQIBADANBgkqhkiG9w0BAQEFAASC\n-----END KEY-----' }])
    expect(hide('a p@ss/w0rd+x=9 b')).toBe('a [vault: A_KEY] b')
    expect(hide(`u=${encodeURIComponent('p@ss/w0rd+x=9')}&`)).toBe('u=[vault: A_KEY]&')
    expect(hide(Buffer.from('p@ss/w0rd+x=9').toString('base64'))).toMatch(/^\[vault: A_KEY\]=*$/)
    expect(hide('sunshine at 1234')).toBe('sunshine at 1234')
    expect(hide('hunter2, but not hunter21')).toBe('[vault: SHORT], but not hunter21')
    expect(hide('line MIIEvQIBADANBgkqhkiG9w0BAQEFAASC')).toBe('line [vault: PEM_KEY]')
    expect(scrub('x p@ss/w0rd+x=9')).toBe('x [vault: A_KEY]')
    expect(holds('hunter2 p@ss/w0rd+x=9').sort()).toEqual(['A_KEY', 'SHORT'])
  })

  it('the mark is never written over a real value', async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mark-'))
    know(mine, [{ name: 'A_KEY', value: 'p@ss/w0rd+x=9' }])
    const f = new FileTools(dir)
    fs.writeFileSync(path.join(dir, 'conf.txt'), 'key: p@ss/w0rd+x=9\nmode: a\n')
    expect(await f.read('conf.txt')).toContain('key: [vault: A_KEY]')
    await expect(f.write('conf.txt', 'key: [vault: A_KEY]\nmode: b\n')).rejects.toThrow(/\$A_KEY/)
    await f.edit('conf.txt', 'mode: a', 'mode: b')
    expect(fs.readFileSync(path.join(dir, 'conf.txt'), 'utf8')).toBe('key: p@ss/w0rd+x=9\nmode: b\n')
  })

  it('keeps names that run this computer free, sets a damaged file aside, and cleans what was pasted', () => {
    const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'vault-')), 'vault.json')
    fs.writeFileSync(file, '{"items": [')
    const v = new Vault(file)
    expect(fs.readFileSync(`${file}.unread`, 'utf8')).toBe('{"items": [')
    const at = { slug: 'demo', threadId: 'demo', job: 'j' }
    for (const name of ['PATH', 'LD_PRELOAD', 'NODE_OPTIONS', 'BASH_ENV', 'GIT_SSH_COMMAND', '9LIVES', 'https_proxy']) expect(() => v.ask({ name, label: 'x', why: 'y' }, at), name).toThrow()
    expect(v.ask({ name: 'github token', label: 'x', why: 'y', where: 'javascript:alert(1)' }, at)).toMatchObject({ ask: { name: 'GITHUB_TOKEN' } })
    expect(v.state().asks[0].where).toBeUndefined()
    expect(cleanValue('  abc\r\ndef \n')).toBe('abc\ndef')
    expect(cleanValue(12)).toBe('')
    v.wipe()
  })
})
