import net from 'node:net'
import dns from 'node:dns/promises'
import { Agent, buildConnector, fetch as fetchWith } from 'undici'

/** Rule 11 / 66 / 67: https only, never private, loopback or link-local addresses. */
export function checkPublicHttps(raw: string): string | null {
  let u: URL
  try { u = new URL(raw) } catch { return 'not a web address' }
  if (u.protocol !== 'https:') return 'only https addresses are allowed'
  if (isPrivateHost(u.hostname)) return 'private or internal addresses are not allowed'
  return null
}

export function isPrivateHost(hostRaw: string): boolean {
  const host = hostRaw.replace(/^\[|\]$/g, '').replace(/\.$/, '').toLowerCase()
  if (host === 'localhost' || host.endsWith('.localhost') || host.endsWith('.local') || host.endsWith('.internal')) return true
  if (net.isIPv4(host)) {
    const [a, b] = host.split('.').map(Number)
    return a === 10 || a === 127 || a === 0 || (a === 169 && b === 254) || (a === 172 && b >= 16 && b <= 31) ||
      (a === 192 && b === 168) || (a === 100 && b >= 64 && b <= 127)
  }
  if (net.isIPv6(host)) {
    if (host === '::1' || host === '::') return true
    if (/^fe[89ab]/.test(host) || /^f[cd]/.test(host)) return true
    if (host.startsWith('::ffff:')) {
      // "::ffff:127.0.0.1", which an address in a link turns into "::ffff:7f00:1".
      const hex = /^::ffff:([0-9a-f]{1,4}):([0-9a-f]{1,4})$/.exec(host)
      if (!hex) return isPrivateHost(host.slice(7))
      const [hi, lo] = [parseInt(hex[1], 16), parseInt(hex[2], 16)]
      return isPrivateHost([hi >> 8, hi & 255, lo >> 8, lo & 255].join('.'))
    }
  }
  return false
}

/** Hosts Rocket itself uses that may well be inside its own network (Fly.io's connector gateway). */
const ours = new Set<string>()
export function trustHost(address: string) { ours.add(new URL(address).hostname.toLowerCase()) }

const PRIVATE = 'private or internal addresses are not allowed'
type Resolver = (host: string) => Promise<string[]>
const resolveHost: Resolver = async (host) => (await dns.lookup(host, { all: true })).map((a) => a.address)

/**
 * fetch, for addresses that came from outside (a link, a connected service): never one that leads inside. A public-looking
 * name can point at this computer itself, and can point somewhere else a moment later. So the name is looked up once, by
 * the connection itself, and that connection goes to an address that was checked, or nowhere. The same for every redirect.
 */
export function publicFetchBy(resolve: Resolver, o: { inside?: (host: string) => boolean; tls?: object } = {}): typeof fetch {
  const inside = o.inside ?? isPrivateHost
  const connect = buildConnector({
    ...o.tls,
    lookup: (host, opts, done) => {
      resolve(host).then((all) => {
        if (all.some(inside)) return done(new Error(PRIVATE), '')
        const family = (opts as { family?: number | string }).family
        const at = all.map((address) => ({ address, family: net.isIPv6(address) ? 6 : 4 })).filter((x) => !(Number(family) > 0) || x.family === Number(family))
        if (!at.length) return done(Object.assign(new Error(`no address for ${host}`), { code: 'ENOTFOUND' }), '')
        if ((opts as { all?: boolean }).all) (done as (e: Error | null, a: typeof at) => void)(null, at)
        else done(null, at[0].address, at[0].family)
      }, (e) => done(e, ''))
    },
  })
  const agent = new Agent({ connect: (to, done) => (inside(to.hostname) ? done(new Error(PRIVATE), null) : connect(to, done)) })
  return (async (input: string | URL | Request, init?: RequestInit) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url
    const bad = checkPublicHttps(url)
    if (bad) throw new Error(bad)
    if (ours.has(new URL(url).hostname.toLowerCase())) return globalThis.fetch(input, init)
    try { return await fetchWith(url, { ...init, dispatcher: agent } as Parameters<typeof fetchWith>[1]) as unknown as Response }
    // "fetch failed" says nothing; the reason is what was in the way.
    catch (e) { throw (e as { cause?: Error }).cause?.message === PRIVATE ? new Error(PRIVATE) : e }
  }) as typeof fetch
}
export const publicFetch = publicFetchBy(resolveHost)
