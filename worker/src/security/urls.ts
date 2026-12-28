import net from 'node:net'
import dns from 'node:dns/promises'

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

type Resolver = (host: string) => Promise<string[]>
const resolveHost: Resolver = async (host) => (await dns.lookup(host, { all: true })).map((a) => a.address)

/** checkPublicHttps, plus where the name really leads: a public-looking name can point at this computer itself. */
export async function checkPublicAddress(raw: string, resolve: Resolver = resolveHost): Promise<string | null> {
  const bad = checkPublicHttps(raw)
  if (bad) return bad
  const host = new URL(raw).hostname.toLowerCase()
  if (ours.has(host) || net.isIP(host.replace(/^\[|\]$/g, ''))) return null
  // A name nobody knows, or no name service: the request itself says so.
  const at = await resolve(host).catch(() => [] as string[])
  return at.some(isPrivateHost) ? 'private or internal addresses are not allowed' : null
}

/** fetch, for addresses that came from outside (a link, a connected service): never one that leads inside. */
export const publicFetch: typeof fetch = async (input, init) => {
  const bad = await checkPublicAddress(typeof input === 'string' ? input : input instanceof URL ? input.href : input.url)
  if (bad) throw new Error(bad)
  return globalThis.fetch(input, init)
}
