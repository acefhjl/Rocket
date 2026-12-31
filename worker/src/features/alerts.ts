import fs from 'node:fs'
import path from 'node:path'
import { createCipheriv, createECDH, createHash, createPrivateKey, createSign, generateKeyPairSync, hkdfSync, randomBytes, randomUUID } from 'node:crypto'

/**
 * Alerts that reach the owner's iPhone when Rocket is closed or the phone has been locked for hours. An app's own push
 * needs a key from the Apple team that signed it, which a signed .ipa doesn't come with. Apple gives the same push to a
 * web page kept on the Home Screen, with a key anyone can make: this computer makes one, shows that page (/__rocket/alerts), and
 * sends the alert straight to Apple itself (Web Push: RFC 8030, 8291 and 8292). No other service sees it.
 */
export interface Subscription { endpoint: string; keys: { p256dh: string; auth: string } }
export interface Alert { title: string; body: string; /** The app it's about: a tap opens it. */ slug?: string; /** A newer alert with the same tag takes the place of the older one. */ tag?: string }

const words = (s: string | undefined, most: number) => {
  // A notification shows plain text: no **bold**, links or headings.
  const t = (s ?? '').replace(/```[\s\S]*?```/g, ' ').replace(/!?\[([^\]]*)\]\([^)]*\)/g, '$1').replace(/[*_`#>]+/g, '').replace(/\s+/g, ' ').trim()
  return t.length > most ? `${t.slice(0, most - 1).trimEnd()}…` : t
}

/** How a run ended, in the same words as the phone's own notification (Alerts.swift). */
export function endAlert(app: string, job: { id: string; slug: string; title?: string; status: string; text?: string; message?: string; error?: string; ending?: string; left?: string }): Alert {
  const said = words(job.message ?? job.text, 200)
  const about = job.title ? `${words(job.title, 60)}: ` : ''
  const a = { slug: job.slug, tag: job.id }
  if (job.status === 'failed') return { ...a, title: `${app}: didn’t work`, body: about + (words(job.error, 200) || 'Open Rocket to see why.') }
  if (job.ending === 'needs_owner') return { ...a, title: `${app} needs you`, body: about + (words(job.left, 200) || said || 'Open Rocket to answer.') }
  if (job.ending === 'unfinished') return { ...a, title: `${app}: not finished`, body: about + (job.left ? `still open: ${words(job.left, 200)}` : said || 'Open Rocket to see how far it got.') }
  return { ...a, title: `${app}: done`, body: about + (said || 'Your change is built.') }
}
export const askAlert = (app: string, slug: string, requestId: string, action: string, deletesData: boolean): Alert => ({
  slug, tag: requestId, title: `${app} needs you`,
  body: deletesData ? `Rocket wants to ${action}. Deleting data can only be approved inside Rocket.` : `Rocket wants to ${action}. Open it to say yes or no.` })

/** The AI asked for a password or key: only Rocket itself has the box for it. */
export const secretAlert = (app: string, slug: string, id: string, label: string): Alert => ({
  slug, tag: id, title: `${app} needs you`, body: `Rocket needs this from you: ${label}. Open the chat to add it safely.` })

interface Phone { id: string; code: string; at: string; sub?: Subscription; /** Fingerprint of what only this phone's page was given when it was set up. */ mine?: string; /** What Apple said last time, when it wasn't yes. */ problem?: string }
interface Stored { key?: { public: string; private: JsonWebKey }; phones: Phone[] }

const b64 = (b: Buffer | ArrayBuffer) => Buffer.from(b as ArrayBuffer).toString('base64url')
const hash = (code: string) => createHash('sha256').update(code).digest('hex')
/** Only the browsers' own push services: this computer never posts anywhere else because a page asked it to. */
const PUSH_HOST = /^(?:[a-z0-9-]+\.)*push\.apple\.com$|^fcm\.googleapis\.com$|^updates\.push\.services\.mozilla\.com$/
const CODE = /^[A-Za-z0-9_-]{22}$/
const DAY = 86_400_000

export function cleanSubscription(raw: any): Subscription | undefined {
  try {
    const u = new URL(String(raw?.endpoint ?? ''))
    if (u.protocol !== 'https:' || u.port || u.username || !PUSH_HOST.test(u.hostname) || u.href.length > 1000) return undefined
    const p256dh = String(raw?.keys?.p256dh ?? ''), auth = String(raw?.keys?.auth ?? '')
    const key = Buffer.from(p256dh, 'base64url')
    if (key.length !== 65 || key[0] !== 4 || Buffer.from(auth, 'base64url').length !== 16) return undefined
    return { endpoint: u.href, keys: { p256dh, auth } }
  } catch { return undefined }
}

/** The message, locked for that one phone (RFC 8291, aes128gcm in a single record). */
export function seal(text: string, sub: Subscription, fixed?: { salt: Buffer; privateKey: Buffer }): Buffer {
  const theirs = Buffer.from(sub.keys.p256dh, 'base64url')
  const mine = createECDH('prime256v1')
  if (fixed) mine.setPrivateKey(fixed.privateKey); else mine.generateKeys()
  const pub = mine.getPublicKey()
  const salt = fixed?.salt ?? randomBytes(16)
  const secret = Buffer.from(hkdfSync('sha256', mine.computeSecret(theirs), Buffer.from(sub.keys.auth, 'base64url'), Buffer.concat([Buffer.from('WebPush: info\0'), theirs, pub]), 32))
  const key = Buffer.from(hkdfSync('sha256', secret, salt, Buffer.from('Content-Encoding: aes128gcm\0'), 16))
  const nonce = Buffer.from(hkdfSync('sha256', secret, salt, Buffer.from('Content-Encoding: nonce\0'), 12))
  const c = createCipheriv('aes-128-gcm', key, nonce)
  const locked = Buffer.concat([c.update(Buffer.concat([Buffer.from(text, 'utf8'), Buffer.from([2])])), c.final(), c.getAuthTag()])
  const head = Buffer.alloc(21)
  salt.copy(head); head.writeUInt32BE(4096, 16); head[20] = pub.length
  return Buffer.concat([head, pub, locked])
}

/** Who is sending, signed (RFC 8292). Apple refuses more than a day ahead. */
export function vapid(endpoint: string, key: { public: string; private: JsonWebKey }, subject: string, now: number): string {
  const part = (o: object) => b64(Buffer.from(JSON.stringify(o)))
  const said = `${part({ typ: 'JWT', alg: 'ES256' })}.${part({ aud: new URL(endpoint).origin, exp: Math.floor(now / 1000) + 12 * 3600, sub: subject })}`
  const signed = createSign('SHA256').update(said).sign({ key: createPrivateKey({ key: key.private as any, format: 'jwk' }), dsaEncoding: 'ieee-p1363' })
  return `vapid t=${said}.${b64(signed)}, k=${key.public}`
}

export class Alerts {
  private s: Stored = { phones: [] }
  private readonly file: string
  /** `url`: this computer's own address, where the page is. */
  constructor(private readonly o: { root: string; url: string; fetch?: typeof fetch; now?: () => number }) {
    this.file = path.join(o.root, 'alerts.json')
    try { const s = JSON.parse(fs.readFileSync(this.file, 'utf8')); if (Array.isArray(s?.phones)) this.s = s } catch { /* none yet */ }
  }

  private now() { return (this.o.now ?? Date.now)() }
  private save() {
    fs.mkdirSync(this.o.root, { recursive: true })
    fs.writeFileSync(`${this.file}.new`, JSON.stringify(this.s), { mode: 0o600 })
    fs.renameSync(`${this.file}.new`, this.file)
  }

  /** This computer's push key, made once: a phone's permission belongs to it. */
  key() {
    if (!this.s.key) {
      const k = generateKeyPairSync('ec', { namedCurve: 'prime256v1' })
      const j = k.publicKey.export({ format: 'jwk' }) as { x: string; y: string }
      this.s.key = { public: b64(Buffer.concat([Buffer.from([4]), Buffer.from(j.x, 'base64url'), Buffer.from(j.y, 'base64url')])), private: k.privateKey.export({ format: 'jwk' }) as JsonWebKey }
      this.save()
    }
    return this.s.key
  }

  /** "Delete all my data": no phone is told anything any more, until alerts are turned on again. */
  forget() {
    this.s = { phones: [] }
    fs.rmSync(this.file, { force: true })
  }

  get on() { return this.s.phones.some((p) => p.sub) }
  state() { return { on: this.on, problem: this.s.phones.find((p) => p.sub && p.problem)?.problem ?? null } }

  /** The page's address for this owner, with a code only they get: without it nobody can ask to be alerted. */
  link(): string {
    this.key()
    const code = b64(randomBytes(16))
    this.s.phones = this.s.phones.filter((p) => p.sub || this.now() - Date.parse(p.at) < 7 * DAY).slice(-10)
    this.s.phones.push({ id: randomUUID(), code: hash(code), at: new Date(this.now()).toISOString() })
    this.save()
    return `${this.o.url.replace(/\/+$/, '')}/__rocket/alerts?code=${code}`
  }

  private phone(code: unknown): Phone | undefined {
    if (typeof code !== 'string' || !CODE.test(code)) return undefined
    const p = this.s.phones.find((x) => x.code === hash(code))
    // A link that was never used stops working after a week.
    return p && (p.sub || this.now() - Date.parse(p.at) < 7 * DAY) ? p : undefined
  }
  knows(code: unknown) { return !!this.phone(code) }

  /**
   * The link opens the page for as long as it's on the Home Screen, so the link alone can't be enough to send the alerts
   * to another phone: once one is set up, only that phone changes it. It shows the word it was given (`mine`), or that it
   * still has the same subscription (set up before there was a word). Returns the word; undefined: refused.
   */
  subscribe(code: unknown, raw: unknown, mine?: unknown): string | undefined {
    const p = this.phone(code), sub = cleanSubscription(raw)
    if (!p || !sub) return undefined
    const known = typeof mine === 'string' && CODE.test(mine) && p.mine === hash(mine)
    if (p.sub && !known && (p.mine || p.sub.endpoint !== sub.endpoint)) return undefined
    const word = known ? mine as string : b64(randomBytes(16))
    p.mine = hash(word)
    // One phone set up twice gets one alert.
    this.s.phones = this.s.phones.filter((x) => x === p || !x.sub)
    p.sub = sub
    delete p.problem
    this.save()
    return word
  }

  off() { this.s.phones = []; this.save() }

  /** True when at least one phone was reached (Apple took the alert). */
  async send(a: Alert): Promise<boolean> {
    let reached = false
    const open = `${this.o.url.replace(/\/+$/, '')}/__rocket/alerts/open${a.slug ? `?app=${encodeURIComponent(a.slug)}` : ''}`
    const text = JSON.stringify({ web_push: 8030, notification: { title: a.title.slice(0, 120), body: a.body.slice(0, 400), navigate: open, lang: 'en-US', silent: false, ...(a.tag ? { tag: a.tag } : {}) } })
    for (const p of [...this.s.phones]) {
      if (!p.sub) continue
      try {
        const r = await (this.o.fetch ?? fetch)(p.sub.endpoint, {
          method: 'POST', signal: AbortSignal.timeout(20_000), redirect: 'error',
          headers: { ttl: String(DAY / 1000), urgency: 'high', 'content-encoding': 'aes128gcm', 'content-type': 'application/octet-stream', authorization: vapid(p.sub.endpoint, this.key(), this.o.url, this.now()) },
          body: new Uint8Array(seal(text, p.sub)),
        })
        const said = r.ok ? '' : (await r.text().catch(() => '')).slice(0, 200)
        if (r.ok) { reached = true; delete p.problem }
        // The page was taken off the Home Screen, or its alerts were turned off.
        else if (r.status === 404 || r.status === 410) this.s.phones = this.s.phones.filter((x) => x !== p)
        else p.problem = `Apple answered ${r.status} ${said}`.trim()
      } catch (e) { p.problem = `Apple couldn't be reached: ${String((e as Error)?.message ?? e).slice(0, 160)}` }
    }
    this.save()
    return reached
  }

  /** The page itself, open to anyone with the link. Undefined: not one of its addresses. */
  async page(method: string, url: URL, body: () => Promise<any>): Promise<{ status: number; type: string; body: string | Buffer; headers?: Record<string, string> } | undefined> {
    if (url.pathname !== '/__rocket/alerts' && !url.pathname.startsWith('/__rocket/alerts/')) return undefined
    const code = url.searchParams.get('code') ?? ''
    const html = (s: string, status = 200) => ({ status, type: 'text/html; charset=utf-8', body: s })
    const json = (o: object, status = 200) => ({ status, type: 'application/json', body: JSON.stringify(o) })
    if (method === 'POST' && url.pathname === '/__rocket/alerts/subscribe') {
      const b = await body().catch(() => undefined)
      const mine = this.subscribe(b?.code, b?.subscription, b?.mine)
      if (!mine) return json({ error: 'This link has ended. Open Rocket, go to Settings, Notifications, and start again.' }, 403)
      const ok = b?.quiet === true || await this.send({ title: 'Alerts are on', body: 'Rocket tells you here when the AI is done, needs you, or couldn’t finish.', tag: 'hello' })
      return json({ ok, mine })
    }
    if (method !== 'GET' && method !== 'HEAD') return json({ error: 'not allowed' }, 405)
    switch (url.pathname) {
      case '/__rocket/alerts': return this.knows(code) ? html(shell(`<main id="page" data-code="${code}" data-key="${this.key().public}"></main><script src="/__rocket/alerts/page.js"></script>`, code)) : html(shell('<main><h1>This link has ended</h1><p>Open Rocket, go to Settings, Notifications, and tap Turn on to get a new one.</p></main>'), 404)
      case '/__rocket/alerts/open': {
        const app = url.searchParams.get('app') ?? ''
        return html(shell(`<main><h1>Opening Rocket</h1><a class="go" id="open" href="rocket://project/${/^[a-z0-9-]{1,64}$/.test(app) ? app : ''}">Open Rocket</a></main><script src="/__rocket/alerts/open.js"></script>`))
      }
      case '/__rocket/alerts/app.webmanifest': return { status: 200, type: 'application/manifest+json', body: JSON.stringify({
        id: '/__rocket/alerts', name: 'Rocket alerts', short_name: 'Rocket alerts', start_url: CODE.test(code) ? `/__rocket/alerts?code=${code}` : '/__rocket/alerts', scope: '/__rocket/alerts', display: 'standalone',
        background_color: '#000000', theme_color: '#000000', icons: [{ src: '/__rocket/alerts/icon.png', sizes: '512x512', type: 'image/png', purpose: 'any' }] }) }
      case '/__rocket/alerts/page.js': return { status: 200, type: 'text/javascript; charset=utf-8', body: PAGE_JS }
      case '/__rocket/alerts/open.js': return { status: 200, type: 'text/javascript; charset=utf-8', body: OPEN_JS }
      case '/__rocket/alerts/worker.js': return { status: 200, type: 'text/javascript; charset=utf-8', body: WORKER_JS, headers: { 'service-worker-allowed': '/__rocket/alerts' } }
      case '/__rocket/alerts/icon.png': return ICON ? { status: 200, type: 'image/png', body: ICON } : json({ error: 'not found' }, 404)
      default: return json({ error: 'not found' }, 404)
    }
  }
}

const ICON = (() => { try { return fs.readFileSync(new URL('../../assets/alerts-icon.png', import.meta.url)) } catch { return undefined } })()

const shell = (inside: string, code?: string) => `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>Rocket alerts</title><meta name="robots" content="noindex"><meta name="color-scheme" content="dark"><meta name="theme-color" content="#000000">
<meta name="apple-mobile-web-app-title" content="Rocket alerts"><link rel="apple-touch-icon" href="/__rocket/alerts/icon.png">${code ? `<link rel="manifest" href="/__rocket/alerts/app.webmanifest?code=${code}">` : ''}
<style>
:root{font:17px/1.4 -apple-system,system-ui,sans-serif;color:#f5f5f3;background:#000}
body{margin:0;min-height:100dvh;display:flex;align-items:center;justify-content:center}
main{box-sizing:border-box;width:100%;max-width:430px;padding:max(28px,env(safe-area-inset-top)) 24px max(28px,env(safe-area-inset-bottom))}
img{width:76px;height:76px;border-radius:18px;display:block;margin-bottom:22px}
h1{font-size:30px;line-height:1.15;letter-spacing:-.02em;margin:0 0 10px}
p{color:#a9a9a4;margin:0 0 18px}
ol{list-style:none;counter-reset:n;margin:22px 0;padding:0;display:grid;gap:10px}
li{counter-increment:n;background:#1b1b1a;border-radius:22px;padding:15px 18px 15px 54px;position:relative}
li::before{content:counter(n);position:absolute;left:16px;top:14px;width:25px;height:25px;border-radius:50%;background:#f5f5f3;color:#000;font-weight:600;font-size:15px;line-height:25px;text-align:center}
b{font-weight:600}
.go{box-sizing:border-box;display:block;width:100%;border:0;border-radius:27px;background:#f5f5f3;color:#000;font:600 17px/54px -apple-system,system-ui,sans-serif;text-align:center;text-decoration:none}
.go:disabled{opacity:.5}
</style></head><body>${inside}</body></html>`

/** Not on the Home Screen yet: how to put it there. On it: one button, and Apple's own question. */
const PAGE_JS = `const page = document.getElementById('page')
const code = page.dataset.code, key = page.dataset.key
const show = (h) => { page.innerHTML = '<img src="/__rocket/alerts/icon.png" alt="">' + h }
const home = navigator.standalone === true || matchMedia('(display-mode: standalone)').matches
const phone = /iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.maxTouchPoints > 1 && /Mac/.test(navigator.userAgent))
const bytes = (s) => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0))
async function turnOn(quiet) {
  const reg = await navigator.serviceWorker.register('/__rocket/alerts/worker.js', { scope: '/__rocket/alerts' })
  await navigator.serviceWorker.ready
  const sub = (await reg.pushManager.getSubscription()) || (await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: bytes(key) }))
  const r = await fetch('/__rocket/alerts/subscribe', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ code, quiet, mine: localStorage.getItem('mine') || undefined, subscription: sub.toJSON() }) })
  const said = await r.json().catch(() => ({}))
  if (!r.ok) throw new Error(said.error || 'Rocket’s computer didn’t answer. Try again.')
  if (said.mine) localStorage.setItem('mine', said.mine)
}
const on = () => show('<h1>Alerts are on</h1><p>Rocket tells you when the AI is done, needs you, or couldn’t finish, also with the phone locked and Rocket closed. Keep this on your Home Screen; you never have to open it again.</p><a class="go" href="rocket://settings/notifications">Back to Rocket</a>')
function ask(problem) {
  show('<h1>Turn on alerts</h1><p>' + (problem ? '' : 'Your iPhone asks once. Tap Allow.') + '</p><button class="go" id="go">Turn on</button>')
  if (problem) page.querySelector('p').textContent = problem
  document.getElementById('go').onclick = async (e) => {
    e.target.disabled = true
    try {
      if ((await Notification.requestPermission()) !== 'granted') return ask('Alerts are off for this page. Turn them on in the iPhone’s Settings, Notifications, Rocket alerts, and come back here.')
      await turnOn(false)
      on()
    } catch (x) { ask(String(x && x.message || x)) }
  }
}
if (phone && !home) show('<h1>Put this on your Home Screen</h1><p>Once is enough. That’s how alerts reach you with Rocket closed.</p><ol><li>Tap <b>Share</b> at the bottom (behind <b>•••</b> if you don’t see it).</li><li>Tap <b>Add to Home Screen</b>, then <b>Add</b>.</li><li>Open <b>Rocket alerts</b> on your Home Screen and tap <b>Turn on</b>.</li></ol>')
else if (!('serviceWorker' in navigator) || !('PushManager' in window)) show('<h1>This browser can’t get alerts</h1><p>Open the link on your iPhone.</p>')
else if (Notification.permission === 'granted') turnOn(true).then(on, (x) => ask(String(x && x.message || x)))
else ask()
`
const OPEN_JS = `const a = document.getElementById('open'); setTimeout(() => { location.href = a.href }, 50)\n`
/** Newer iPhones show the alert from its own words; this is for the ones that leave it to the page. */
const WORKER_JS = `self.addEventListener('install', () => self.skipWaiting())
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()))
self.addEventListener('push', (e) => {
  let n = {}
  try { n = e.data.json().notification || {} } catch {}
  e.waitUntil(self.registration.showNotification(n.title || 'Rocket', { body: n.body || '', tag: n.tag, icon: '/__rocket/alerts/icon.png', data: { open: n.navigate } }))
})
self.addEventListener('notificationclick', (e) => { e.notification.close(); e.waitUntil(self.clients.openWindow((e.notification.data && e.notification.data.open) || '/__rocket/alerts/open')) })
`
