import http from 'node:http'
import fs from 'node:fs'
import fsp from 'node:fs/promises'
import { pipeline } from 'node:stream'
import { WebSocketServer, type WebSocket } from 'ws'
import { secretMatches, hashedSecret } from './auth.js'
import { scrub } from './security/scrub.js'

export const VERSION = '0.1.0'

export interface Handlers {
  route(method: string, path: string, body: any): Promise<{ status: number; body: unknown }>
  /** GET of a file kept on this computer (a file sent in a chat, a Canvas file): its place on disk and its name. */
  file?(path: string): Promise<{ path: string; name: string } | undefined>
  /** Pages anyone with their link may open: the one that turns on alerts (see features/alerts.ts). */
  page?(method: string, url: URL, body: () => Promise<any>): Promise<{ status: number; type: string; body: string | Buffer; headers?: Record<string, string> } | undefined>
}

/** Those pages load nothing from anywhere else, and never pass their link on. */
const PAGE_HEADERS = {
  'content-security-policy': "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; img-src 'self'; connect-src 'self'; manifest-src 'self'; worker-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
  'referrer-policy': 'no-referrer', 'x-content-type-options': 'nosniff', 'cache-control': 'no-store',
}

/**
 * The build computer's service: authenticated HTTP plus a WebSocket for live progress.
 * The sandbox itself refuses outside traffic without E2B's traffic token (allowPublicTraffic: false);
 * this secret is a second lock, compared in constant time.
 */
export interface SecretStore {
  get(): string | null
  /** First claim wins. Only the phone can reach the sandbox (E2B traffic token), so it is the first caller. */
  claim(s: string): void
}

export function fixedSecret(s: string): SecretStore {
  return { get: () => s, claim: () => { throw new Error('already set') } }
}

/**
 * `verifyOwner`: on a computer anyone can reach (a Sprite with a public URL), pairing needs proof that it's the
 * owner: the phone's GitHub sign-in, checked with GitHub. A proven owner may pair again (a new install), which
 * replaces the old secret.
 */
export interface ServerOptions {
  verifyOwner?: (githubToken: string) => Promise<boolean>
  /** The phone's live preview on this computer (see spritePreview.ts): its requests carry a preview cookie, never the secret. */
  preview?: {
    handles(req: http.IncomingMessage): boolean
    serve(req: http.IncomingMessage, res: http.ServerResponse): void
    upgrade(req: http.IncomingMessage, socket: import('node:stream').Duplex, head: Buffer): boolean
  }
}

/** Who's asking, as the proxy in front of this computer says it (earlier addresses in the list are the caller's own words). */
const callerOf = (req: http.IncomingMessage) => String(req.headers['fly-client-ip'] ?? '') || String(req.headers['x-forwarded-for'] ?? '').split(',').pop()!.trim()

/** Failed tries of the last minute, by caller. */
class Refusals {
  private at = new Map<string, number[]>()
  /** The owner's sign-in once it was right: somebody else's failed tries never keep the owner's phone out. */
  private good?: string
  constructor(private readonly most = 20, private readonly ms = 60_000) {}
  private recent(who: string) { return (this.at.get(who) ?? []).filter((t) => Date.now() - t < this.ms) }
  /** `who` empty: the proxy didn't say, so everyone counts together, and one of them must not shut out the rest. */
  tooMany(who: string, signIn: string) { return this.recent(who).length >= (who ? this.most : this.most * 15) && this.good !== hashedSecret(signIn) }
  right(signIn: string) { this.good = hashedSecret(signIn) }
  add(who: string) {
    if (this.at.size > 1000) for (const k of [...this.at.keys()]) if (!this.recent(k).length) this.at.delete(k)
    this.at.set(who, [...this.recent(who), Date.now()])
  }
}

export function createServer(secrets: string | SecretStore, handlers: Handlers, opts: ServerOptions = {}) {
  const store = typeof secrets === 'string' ? fixedSecret(secrets) : secrets
  const sockets = new Set<WebSocket>()
  const refused = new Refusals()
  const handle = async (req: http.IncomingMessage, res: http.ServerResponse) => {
    const send = (status: number, body: unknown) => { res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(body)) }
    const url = URL.parse(req.url ?? '/', 'http://localhost')
    if (!url) return send(400, { error: 'bad address' })
    if (handlers.page && url.pathname.startsWith('/__rocket/')) {
      const small = async () => {
        const parts: Buffer[] = []
        let size = 0
        for await (const chunk of req) { parts.push(chunk); size += chunk.length; if (size > 10_000) throw new Error('too long') }
        return JSON.parse(Buffer.concat(parts).toString('utf8'))
      }
      const r = await handlers.page(req.method ?? 'GET', url, small)
      if (!r) return send(404, { error: 'not found' })
      res.writeHead(r.status, { 'content-type': r.type, ...PAGE_HEADERS, ...r.headers })
      res.end(req.method === 'HEAD' ? undefined : r.body)
      return
    }
    if (opts.preview?.handles(req)) return opts.preview.serve(req, res)
    if (url.pathname === '/health') return send(200, { ok: true, version: VERSION, claimed: store.get() !== null })
    if (url.pathname === '/claim' && req.method === 'POST') {
      const offered = req.headers['x-rocket-secret']
      if (opts.verifyOwner) {
        // Every try is a question to GitHub, and anyone can reach this address: someone who keeps failing has to wait.
        const from = callerOf(req)
        const gh = req.headers['x-github-token']
        // What isn't even shaped like a sign-in is no question for GitHub, and takes no one's turn.
        if (typeof gh !== 'string' || !/^[\x21-\x7e]{20,1000}$/.test(gh)) return send(401, { error: 'Sign in to GitHub as this computer\'s owner first.' })
        if (refused.tooMany(from, gh)) return send(429, { error: 'Too many tries. Wait a minute, then try again.' })
        if (!(await opts.verifyOwner(gh).catch(() => false))) { refused.add(from); return send(401, { error: 'Sign in to GitHub as this computer\'s owner first.' }) }
        refused.right(gh)
        if (typeof offered !== 'string' || offered.length < 32) return send(400, { error: 'secret too short' })
        store.claim(offered)
        return send(200, { claimed: true })
      }
      const current = store.get()
      if (current !== null) return secretMatches(offered, current) ? send(200, { claimed: true }) : send(409, { error: 'already claimed' })
      if (typeof offered !== 'string' || offered.length < 32) return send(400, { error: 'secret too short' })
      store.claim(offered)
      return send(200, { claimed: true })
    }
    const secret = store.get()
    if (secret === null || !secretMatches(req.headers['x-rocket-secret'], secret)) {
      res.writeHead(401, { 'content-type': 'application/json' })
      res.end(JSON.stringify({ error: 'not allowed' }))
      return
    }
    if (req.method === 'GET' && handlers.file) {
      const f = await handlers.file(url.pathname).catch(() => undefined)
      if (f) {
        try {
          const st = await fsp.stat(f.path)
          res.writeHead(200, { 'content-type': 'application/octet-stream', 'content-length': String(st.size),
            'content-disposition': `attachment; filename*=UTF-8''${encodeURIComponent(f.name)}` })
          pipeline(fs.createReadStream(f.path), res, () => { /* a failed read or a phone that left: the answer just ends */ })
        } catch { send(404, { error: 'That file is gone.' }) }
        return
      }
    }
    // Bytes first, text once: a letter split across two network chunks (emoji, Chinese, accents) stays whole.
    const parts: Buffer[] = []
    let size = 0
    for await (const chunk of req) { parts.push(chunk); size += chunk.length; if (size > 64_000_000) { res.writeHead(413); res.end(); return } }
    const raw = Buffer.concat(parts).toString('utf8')
    let body: any = undefined
    try { body = raw ? JSON.parse(raw) : undefined } catch { res.writeHead(400); res.end(JSON.stringify({ error: 'bad json' })); return }
    try {
      const r = await handlers.route(req.method ?? 'GET', url.pathname, body)
      res.writeHead(r.status, { 'content-type': 'application/json' })
      res.end(JSON.stringify(r.body))
    } catch (e) {
      // Keep the real reason (secrets removed) so the phone can show it under Details.
      const detail = scrub(String((e as any)?.stderr || (e as Error)?.message || e)).trim().slice(0, 800)
      console.error(`${req.method} ${url.pathname} failed: ${detail}`)
      const status = typeof (e as any)?.httpStatus === 'number' ? (e as any).httpStatus : 500
      res.writeHead(status, { 'content-type': 'application/json' })
      res.end(JSON.stringify({ error: (e as any)?.friendly ?? 'Something went wrong. Try again.', detail }))
    }
  }
  // One bad request only ever fails itself: an error nobody catches would stop this computer and every running job.
  const server = http.createServer((req, res) => {
    handle(req, res).catch((e) => {
      console.error(`${req.method} request failed: ${scrub(String((e as Error)?.message ?? e)).slice(0, 300)}`)
      if (res.headersSent || res.destroyed) { res.destroy(); return }
      res.writeHead(500, { 'content-type': 'application/json' })
      res.end(JSON.stringify({ error: 'Something went wrong. Try again.' }))
    })
  })
  const wss = new WebSocketServer({ noServer: true })
  server.on('upgrade', (req, socket, head) => {
    socket.on('error', () => socket.destroy())
    try {
      if (opts.preview?.upgrade(req, socket, head)) return
      const secret = store.get()
      if (secret === null || !secretMatches(req.headers['x-rocket-secret'], secret)) { socket.write('HTTP/1.1 401 Unauthorized\r\n\r\n'); socket.destroy(); return }
      wss.handleUpgrade(req, socket, head, (ws) => {
        sockets.add(ws)
        ws.on('error', () => ws.terminate())
        ws.on('close', () => sockets.delete(ws))
      })
    } catch (e) {
      console.error(`connection failed: ${scrub(String((e as Error)?.message ?? e)).slice(0, 300)}`)
      socket.destroy()
    }
  })
  return {
    server,
    broadcast(event: unknown) {
      const s = JSON.stringify(event)
      for (const ws of sockets) if (ws.readyState === ws.OPEN) ws.send(s)
    },
    get clients() { return sockets.size },
  }
}
