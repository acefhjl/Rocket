/**
 * What the owner keeps in the vault (features/vault.ts), so it can be taken out of whatever the AI reads and whatever
 * is saved. scrub.ts looks for what reads like a password; this knows the exact ones, whatever they look like.
 */
export interface Known { name: string; value: string; /** A login's user name. */ user?: string }

const lists = new Map<object, Known[]>()
let find: RegExp | undefined
let names = new Map<string, string>()

/** Taking out "sunshine" or "1234" everywhere would eat ordinary words and numbers from the files the AI works on. */
const ordinary = (v: string) => v.length < 5 || (v.length < 12 && /^(?:[A-Z]?[a-z]+|[A-Z]+)$/.test(v)) || (v.length < 6 && /^\d+$/.test(v))

const escape = (s: string) => s.replace(/[.*+?^${}()|[\]\\/-]/g, '\\$&')
const b64 = (s: string) => Buffer.from(s).toString('base64').replace(/=+$/, '')

/** The ways one value is written: as it is, in an address, inside quotes, and the way a sign-in goes over the web. */
function written(k: Known): string[] {
  const v = k.value
  const out = [v, JSON.stringify(v).slice(1, -1)]
  try { out.push(encodeURIComponent(v)) } catch { /* half a character: it has no form for an address */ }
  if (v.length >= 8) out.push(b64(v), b64(v).replace(/\+/g, '-').replace(/\//g, '_'))
  if (k.user) out.push(b64(`${k.user}:${v}`))
  // A key file is often shown line by line.
  if (v.includes('\n')) out.push(...v.split(/\r?\n/).map((l) => l.trim()).filter((l) => /[A-Za-z0-9+/=_-]{24}/.test(l)))
  return out
}

/** Everything one vault holds now; it replaces what was given before. */
export function know(vault: object, list: Known[]) {
  if (list.length) lists.set(vault, list)
  else lists.delete(vault)
  names = new Map()
  for (const k of [...lists.values()].flat()) {
    if (ordinary(k.value)) continue
    for (const w of written(k)) if (!names.has(w)) names.set(w, k.name)
  }
  // The longest first: one value can be the start of another. A short one only where it stands by itself.
  const parts = [...names.keys()].sort((a, b) => b.length - a.length).map((w) => {
    if (w.length >= 16) return escape(w)
    return `${/^[A-Za-z0-9]/.test(w) ? '(?<![A-Za-z0-9])' : ''}${escape(w)}${/[A-Za-z0-9]$/.test(w) ? '(?![A-Za-z0-9])' : ''}`
  })
  find = parts.length ? new RegExp(parts.join('|'), 'g') : undefined
}

/** The same text with [vault: NAME] where a saved value was. */
export function hide(text: string): string {
  return find ? text.replace(find, (m) => `[vault: ${names.get(m)}]`) : text
}

/** The same for everything written inside a value. */
export function hideAll<T>(value: T): T {
  if (!find) return value
  if (typeof value === 'string') return hide(value) as T
  if (Array.isArray(value)) return value.map(hideAll) as T
  if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, hideAll(v)])) as T
  return value
}

/** Which saved values are written in it, by name. */
export function holds(text: string): string[] {
  return find ? [...new Set([...text.matchAll(find)].map((m) => names.get(m[0])!))] : []
}

export const knowsAny = () => !!find

/** The first saved value a text only has the mark of: written to a file, the mark would take the value's place. */
export function markIn(text: string): string | undefined {
  const have = new Set(names.values())
  return [...text.matchAll(/\[vault: ([A-Z][A-Z0-9_]*)\]/g)].map((m) => m[1]).find((n) => have.has(n))
}
