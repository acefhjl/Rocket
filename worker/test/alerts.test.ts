import { afterEach, describe, expect, it } from 'vitest'
import { createDecipheriv, createECDH, createPublicKey, hkdfSync, randomBytes, verify } from 'node:crypto'
import fs from 'node:fs'
import path from 'node:path'
import { Alerts, cleanSubscription, endAlert, seal, vapid } from '../src/features/alerts.js'
import { scripted, startApp, money } from './helpers.js'

let t: Awaited<ReturnType<typeof startApp>> | undefined
afterEach(() => { t?.close(); t = undefined })

const APPLE = 'https://web.push.apple.com/QGuidK-token'
/** A phone that turned alerts on: it can open what is sent to it, like Safari does. */
function phone(endpoint = APPLE) {
  const keys = createECDH('prime256v1'), auth = randomBytes(16)
  keys.generateKeys()
  const sub = { endpoint, keys: { p256dh: keys.getPublicKey().toString('base64url'), auth: auth.toString('base64url') } }
  const open = (body: Uint8Array) => {
    const b = Buffer.from(body), salt = b.subarray(0, 16), theirs = b.subarray(21, 21 + b[20]), locked = b.subarray(21 + b[20])
    const secret = Buffer.from(hkdfSync('sha256', keys.computeSecret(theirs), auth, Buffer.concat([Buffer.from('WebPush: info\0'), keys.getPublicKey(), theirs]), 32))
    const key = Buffer.from(hkdfSync('sha256', secret, salt, Buffer.from('Content-Encoding: aes128gcm\0'), 16)), nonce = Buffer.from(hkdfSync('sha256', secret, salt, Buffer.from('Content-Encoding: nonce\0'), 12))
    const d = createDecipheriv('aes-128-gcm', key, nonce)
    d.setAuthTag(locked.subarray(-16))
    return JSON.parse(Buffer.concat([d.update(locked.subarray(0, -16)), d.final()]).subarray(0, -1).toString('utf8'))
  }
  return { sub, open }
}
/** Apple's push service: keeps what it gets, and answers what it's told to. */
function apple(answers: (number | Error)[] = []) {
  const got: { url: string; headers: Record<string, string>; body: Uint8Array }[] = []
  const f = (async (url: any, init: any) => {
    got.push({ url: String(url), headers: init.headers, body: init.body })
    const a = answers.shift() ?? 201
    if (a instanceof Error) throw a
    return new Response(a >= 400 ? '{"reason":"BadJwtToken"}' : null, { status: a })
  }) as typeof fetch
  return { got, fetch: f }
}
const until = async (ok: () => boolean) => { for (let k = 0; k < 200 && !ok(); k++) await new Promise((r) => setTimeout(r, 10)); expect(ok()).toBe(true) }
const later = (ms: number) => new Promise((r) => setTimeout(r, ms))

describe('an alert, locked for one phone', () => {
  it('is what the standard’s own example says (RFC 8291, appendix A)', () => {
    const b = (s: string) => Buffer.from(s, 'base64url')
    const out = seal('When I grow up, I want to be a watermelon', { endpoint: APPLE, keys: { p256dh: 'BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4', auth: 'BTBZMqHH6r4Tts7J_aSIgg' } },
      { salt: b('DGv6ra1nlYgDCS1FRnbzlw'), privateKey: b('yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw') })
    expect(out.toString('base64url')).toBe('DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN')
  })
  it('says who sends it, signed', () => {
    const a = new Alerts({ root: fs.mkdtempSync('/tmp/al-'), url: 'https://rocket.example' })
    const h = vapid(APPLE, a.key(), 'https://rocket.example', Date.parse('2026-12-27T12:00:00Z'))
    const [, jwt, k] = /^vapid t=([^,]+), k=(.+)$/.exec(h)!
    const [head, claims, sig] = jwt.split('.')
    expect(JSON.parse(Buffer.from(claims, 'base64url').toString())).toEqual({ aud: 'https://web.push.apple.com', exp: Date.parse('2026-12-28T00:00:00Z') / 1000, sub: 'https://rocket.example' })
    const raw = Buffer.from(k, 'base64url')
    const pub = createPublicKey({ key: { kty: 'EC', crv: 'P-256', x: raw.subarray(1, 33).toString('base64url'), y: raw.subarray(33).toString('base64url') }, format: 'jwk' })
    expect(verify('sha256', Buffer.from(`${head}.${claims}`), { key: pub, dsaEncoding: 'ieee-p1363' }, Buffer.from(sig, 'base64url'))).toBe(true)
  })
  it('only ever goes to a push service', () => {
    const { sub } = phone()
    expect(cleanSubscription(sub)).toEqual(sub)
    for (const endpoint of ['https://evil.example/x', 'http://web.push.apple.com/x', 'https://web.push.apple.com.evil.example/x', 'https://me@web.push.apple.com/x', 'https://web.push.apple.com:8443/x', 'https://127.0.0.1/x', '']) expect(cleanSubscription({ ...sub, endpoint })).toBeUndefined()
    expect(cleanSubscription({ ...sub, keys: { p256dh: 'AAAA', auth: sub.keys.auth } })).toBeUndefined()
  })
})

describe('turning alerts on', () => {
  it('needs the owner’s own link, and survives a restart', async () => {
    const a = apple(), p = phone(), root = fs.mkdtempSync('/tmp/al-')
    const make = () => new Alerts({ root, url: 'https://rocket.example', fetch: a.fetch })
    const one = make()
    const code = new URL(one.link()).searchParams.get('code')!
    expect(one.subscribe('x'.repeat(22), p.sub)).toBeUndefined()
    expect(one.subscribe(undefined, p.sub)).toBeUndefined()
    expect(one.on).toBe(false)
    expect(one.subscribe(code, p.sub)).toBeTruthy()
    // The code itself isn't kept.
    expect(fs.readFileSync(path.join(root, 'alerts.json'), 'utf8')).not.toContain(code)
    const again = make()
    expect(again.key()).toEqual(one.key())
    expect(await again.send({ title: 'Hi', body: 'There', slug: 'demo', tag: 'j1' })).toBe(true)
    expect(a.got[0]).toMatchObject({ url: APPLE, headers: { urgency: 'high', ttl: '86400', 'content-encoding': 'aes128gcm' } })
    expect(p.open(a.got[0].body)).toEqual({ web_push: 8030, notification: { title: 'Hi', body: 'There', navigate: 'https://rocket.example/__rocket/alerts/open?app=demo', lang: 'en-US', silent: false, tag: 'j1' } })
  })
  /** The second report, 29 Dec: whoever had the link could send the owner's alerts to a phone of their own. */
  it('once a phone is set up, its link moves the alerts to no other phone', async () => {
    const a = apple(), mine = phone(), theirs = phone(), root = fs.mkdtempSync('/tmp/al-')
    // The same helper gives every phone one address; another phone has another.
    const other = { ...theirs.sub, endpoint: `${APPLE}-other` }, renewed = { ...mine.sub, endpoint: `${APPLE}-renewed` }
    const al = new Alerts({ root, url: 'https://rocket.example', fetch: a.fetch })
    const code = new URL(al.link()).searchParams.get('code')!
    const word = al.subscribe(code, mine.sub)!
    expect(al.subscribe(code, other)).toBeUndefined()
    expect(al.subscribe(code, other, 'x'.repeat(22))).toBeUndefined()
    await al.send({ title: 'Hi', body: 'There' })
    expect(a.got.map((g) => g.url)).toEqual([APPLE])
    // The phone itself, opened again, also after Apple gave it a new address.
    expect(al.subscribe(code, mine.sub, word)).toBe(word)
    expect(al.subscribe(code, renewed, word)).toBe(word)
    await al.send({ title: 'Hi', body: 'There' })
    expect(a.got.at(-1)!.url).toBe(`${APPLE}-renewed`)
    // Neither the code nor the word is on disk.
    expect(fs.readFileSync(path.join(root, 'alerts.json'), 'utf8')).not.toContain(word)
  })
  it('a phone set up before that goes on working, and gets its word when it opens the page', () => {
    const root = fs.mkdtempSync('/tmp/al-'), p = phone(), make = () => new Alerts({ root, url: 'https://rocket.example' })
    const code = new URL(make().link()).searchParams.get('code')!
    make().subscribe(code, p.sub)
    const file = path.join(root, 'alerts.json'), was = JSON.parse(fs.readFileSync(file, 'utf8'))
    for (const x of was.phones) delete x.mine
    fs.writeFileSync(file, JSON.stringify(was))
    expect(make().subscribe(code, { ...p.sub, endpoint: `${APPLE}-other` })).toBeUndefined()
    const word = make().subscribe(code, p.sub)
    expect(word).toMatch(/^[A-Za-z0-9_-]{22}$/)
    expect(make().subscribe(code, { ...p.sub, endpoint: `${APPLE}-renewed` }, word)).toBe(word)
  })
  it('a link nobody used ends after a week', () => {
    let at = Date.parse('2026-12-27T12:00:00Z')
    const a = new Alerts({ root: fs.mkdtempSync('/tmp/al-'), url: 'https://rocket.example', now: () => at })
    const code = new URL(a.link()).searchParams.get('code')!
    expect(a.knows(code)).toBe(true)
    at += 8 * 86_400_000
    expect(a.subscribe(code, phone().sub)).toBeUndefined()
  })
  it('a phone that took the page off its Home Screen is forgotten; another refusal is shown', async () => {
    const a = apple([403, 410]), al = new Alerts({ root: fs.mkdtempSync('/tmp/al-'), url: 'https://rocket.example', fetch: a.fetch })
    al.subscribe(new URL(al.link()).searchParams.get('code'), phone().sub)
    expect(await al.send({ title: 'a', body: 'b' })).toBe(false)
    expect(al.state()).toEqual({ on: true, problem: 'Apple answered 403 {"reason":"BadJwtToken"}' })
    expect(await al.send({ title: 'a', body: 'b' })).toBe(false)
    expect(al.state()).toEqual({ on: false, problem: null })
  })
})

describe('what it says', () => {
  const job = { id: 'j', slug: 'retold', title: 'Finish the Retold plan', status: 'done', text: 'The **whole** story is in, see [the plan](x).' }
  it('done only when it is', () => {
    expect(endAlert('Retold', job)).toMatchObject({ title: 'Retold: done', body: 'Finish the Retold plan: The whole story is in, see the plan.' })
    expect(endAlert('Retold', { ...job, ending: 'unfinished', left: 'online play' })).toMatchObject({ title: 'Retold: not finished', body: 'Finish the Retold plan: still open: online play' })
    expect(endAlert('Retold', { ...job, ending: 'needs_owner', left: 'which color' })).toMatchObject({ title: 'Retold needs you', body: 'Finish the Retold plan: which color' })
    expect(endAlert('Retold', { ...job, status: 'failed', error: 'No money left.' })).toMatchObject({ title: 'Retold: didn’t work', body: 'Finish the Retold plan: No money left.' })
  })
})

describe('Rocket’s computer tells the owner when the phone can’t', () => {
  async function start(turns: Parameters<typeof scripted>[0], answers: (number | Error)[] = [], extra: object = {}) {
    const a = apple(answers), p = phone(), busy: boolean[] = []
    t = await startApp({ model: () => scripted(turns), fetchImpl: a.fetch, publicUrl: 'https://rocket.example', tellAfterMs: 150, onBusy: (b) => busy.push(b), ...extra })
    const url = new URL((await t.call('POST', '/alerts/link')).body.url)
    const sub = (code: string | null) => fetch(`http://127.0.0.1:${t!.port}/__rocket/alerts/subscribe`, { method: 'POST', body: JSON.stringify({ code, quiet: true, subscription: p.sub }) })
    return { a, p, busy, url, sub, code: url.searchParams.get('code'), said: () => a.got.map((g) => p.open(g.body).notification) }
  }
  const build = async (message = 'Make it') => (await t!.call('POST', '/quick-build', { ...money, slug: 'demo', message })).body.jobId as string

  it('the page opens with the owner’s link only, and nothing else opens without the secret', async () => {
    const s = await start([])
    const get = (p: string) => fetch(`http://127.0.0.1:${t!.port}${p}`)
    const page = await get(s.url.pathname + s.url.search)
    expect(page.status).toBe(200)
    expect(page.headers.get('content-security-policy')).toContain("default-src 'none'")
    expect(page.headers.get('referrer-policy')).toBe('no-referrer')
    expect((await get('/__rocket/alerts?code=' + 'a'.repeat(22))).status).toBe(404)
    expect((await get('/__rocket/alerts/worker.js')).headers.get('service-worker-allowed')).toBe('/__rocket/alerts')
    expect((await get('/__rocket/alerts/icon.png')).headers.get('content-type')).toBe('image/png')
    expect((await get('/__rocket/other')).status).toBe(404)
    expect((await get('/alerts')).status).toBe(401)
    expect(await (await get('/__rocket/alerts/open?app=%22%3E%3Cscript%3E')).text()).toContain('href="rocket://project/"')
    expect((await s.sub('b'.repeat(22))).status).toBe(403)
    expect((await t!.call('GET', '/alerts')).body).toEqual({ on: false, problem: null })
  })

  it('sends how it ended, and stays awake until it’s out', async () => {
    const s = await start([() => ({ text: 'Your app is blue now.' })], [new Error('offline'), 201])
    expect((await s.sub(s.code)).status).toBe(200)
    await t!.waitFor(await build())
    await until(() => s.a.got.length === 2)
    expect(s.said()[1]).toMatchObject({ title: 'Rocket: done', body: 'Your app is blue now.' })
    await until(() => s.busy.at(-1) === false)
    expect(s.busy).toEqual([true, false])
  })

  it('not when the phone showed it itself, and not after Stop', async () => {
    const s = await start([() => ({ text: 'One.' }), () => ({ calls: [{ name: 'run_command', input: { command: 'sleep 20' } }] })], [], { localCommands: true })
    await s.sub(s.code)
    const id = await build()
    await t!.waitFor(id)
    await t!.call('POST', `/told/${id}`)
    const second = await build()
    await later(50)
    await t!.call('POST', `/jobs/${second}/stop`)
    await t!.waitFor(second)
    await later(400)
    expect(s.a.got).toHaveLength(0)
  })

  it('nothing is sent before the owner turned it on', async () => {
    const s = await start([() => ({ text: 'One.' })])
    await t!.waitFor(await build())
    await later(300)
    expect(s.a.got).toHaveLength(0)
    expect(s.busy).toEqual([true, false])
  })

  it('a run cut off by a restart is told too', async () => {
    const s = await start([])
    await s.sub(s.code)
    const id = '22222222-2222-4222-8222-222222222222', dir = path.join(t!.root, 'bc', 'jobs')
    fs.mkdirSync(dir, { recursive: true })
    fs.writeFileSync(path.join(dir, `${id}.json`), JSON.stringify({ id, slug: 'demo', kind: 'quick', status: 'running', title: 'Finish the plan' }))
    await t!.coldWake()
    await until(() => s.a.got.length === 1)
    expect(s.said()[0].title).toBe('Rocket: didn’t work')
  })
})
