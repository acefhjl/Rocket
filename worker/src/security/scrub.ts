/** Rule 1 and 16: remove anything that looks like a secret before saving or sending text. */
const KEYS: RegExp[] = [
  /(?<![A-Za-z0-9])sk-ant-[A-Za-z0-9_-]{16,}/g,
  // Not "task-list-with-reminders": a key starts the word, and holds a digit or one long run.
  /(?<![A-Za-z0-9])sk-(?=[A-Za-z0-9_-]*(?:\d|[A-Za-z0-9]{20}))[A-Za-z0-9_-]{16,}/g,
  /gh[pousr]_[A-Za-z0-9]{20,}/g,
  /github_pat_[A-Za-z0-9_]{20,}/g,
  /e2b_[A-Za-z0-9]{20,}/g,
  /AIza[0-9A-Za-z_-]{30,}/g,
  /sbp_[A-Za-z0-9]{20,}/g,
  /eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/g,
  /(?<!\d)\d{8,12}:AA[A-Za-z0-9_-]{30,}/g,
  /-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----/g,
]

/** `password: …`, `API_KEY=…`, `"token": "…"`: the name, what's between, a quote when there is one, and the value. */
const NAMED = /(api[_-]?key|secret|password|token)(["']?\s*[:=]\s*)(["'`]?)([A-Za-z0-9_.+/=-]{12,})/gi

/** A line of an env file or a shell: DB_PASSWORD=correct-horse-battery. No spaces, so it isn't code. */
const ENV = /\b((?:[A-Z][A-Z0-9_]*_)?(?:API_?KEY|SECRET|PASSWORD|TOKEN)(?:_[A-Z0-9_]+)?=)(["']?)([A-Za-z0-9_.+/=@!%^*-]{12,})(?![([{$])/g
const PLACEHOLDER = /^(your|my|the|an?|some|example|change|replace|insert|x{3})[-_.x]/i
const CODE = /^[A-Za-z_][\w-]*(?:[./][A-Za-z_][\w-]*)+[./]?$/

/**
 * Only a value that reads like a key goes. Code after the same words (`token = localStorage.getItem(…)`,
 * `apiKey: import.meta.env.VITE_API_KEY`) stays as it is: the AI has to see the file it's changing.
 */
function readsLikeKey(value: string, quoted: boolean, next: string): boolean {
  if (!/\d/.test(value) || !/[A-Za-z]/.test(value)) return false
  // A call, an index or a longer expression: code, not a value.
  if (!quoted && /^[([{$]/.test(next)) return false
  // name.name.name, or a path: words that happen to hold a digit.
  if (CODE.test(value) && !/[A-Za-z0-9]{24}/.test(value)) return false
  // Letters and digits mixed through each other, or one long run in small letters, the way keys are and names
  // (sha256Digest, step2Token) aren't.
  const turns = (value.match(/[A-Za-z](?=\d)|\d(?=[A-Za-z])/g) ?? []).length
  return turns >= 3 || /^[a-z0-9]{16,}$/.test(value)
}

export function scrub(text: string): string {
  let out = text
  for (const re of KEYS) out = out.replace(re, '[secret removed]')
  out = out.replace(ENV, (m, name: string, quote: string, value: string) => PLACEHOLDER.test(value) || CODE.test(value) ? m : `${name}${quote}[secret removed]`)
  return out.replace(NAMED, (m, name: string, between: string, quote: string, value: string, at: number, all: string) =>
    readsLikeKey(value, quote !== '', all.slice(at + m.length, at + m.length + 1)) ? `${name}${between}${quote}[secret removed]` : m)
}

/** The same for everything written inside a value, piece by piece: the marks JSON adds would hide a quoted key. */
export function scrubAll<T>(value: T): T {
  if (typeof value === 'string') return scrub(value) as T
  if (Array.isArray(value)) return value.map(scrubAll) as T
  if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, scrubAll(v)])) as T
  return value
}

export const containsSecret = (t: string) => scrub(t) !== t

/** Files never sent to the model (rule 16). */
export function isSecretFile(rel: string): boolean {
  const base = rel.split('/').pop() ?? ''
  return /^\.env(\..*)?$/.test(base) || /\.(pem|p8|p12|key|keystore|jks|mobileprovision)$/.test(base)
}
