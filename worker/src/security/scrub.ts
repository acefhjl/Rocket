import { hide } from './known.js'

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
  /(?<![A-Za-z0-9])[rs]k_(?:live|test)_[A-Za-z0-9]{10,}/g,
  /(?<![A-Za-z0-9])whsec_[A-Za-z0-9+/=]{20,}/g,
  /(?<![A-Za-z0-9])(?:AKIA|ASIA)[0-9A-Z]{16}(?![A-Za-z0-9])/g,
  /(?<![A-Za-z0-9])xox[abeoprs]-[A-Za-z0-9-]{16,}/g,
  /(?<![A-Za-z0-9])npm_[A-Za-z0-9]{36}/g,
  /(?<![A-Za-z0-9])glpat-[A-Za-z0-9_-]{20,}/g,
  /(?<![A-Za-z0-9])hf_[A-Za-z0-9]{30,}/g,
  /(?<![A-Za-z0-9])SG\.[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{16,}/g,
  /(?<![A-Za-z0-9])fm[12][ar]?_[A-Za-z0-9+/=_-]{20,}/g,
  /-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----/g,
]

/** `password: …`, `API_KEY=…`, `"token": "…"`: the name, what's between, a quote when there is one, and the value. */
const NAMED = /(api[_-]?key|secret|password|token)(["']?\s*[:=]\s*)(["'`]?)([A-Za-z0-9_.+/=-]{12,})/gi

/** A line of an env file or a shell: DB_PASSWORD=correct-horse-battery, PGPASSWORD=… No spaces, so it isn't code. */
const ENV = /\b((?:[A-Z][A-Z0-9_]*)?(?:API_?KEY|SECRET|PASSWORD|TOKEN)(?:_[A-Z0-9_]+)?=)(["']?)([A-Za-z0-9_.+/=@!%^*-]{12,})(?![([{$])/g
/** Any other KEY=: STORAGE_KEY=list.v2 is a name, so only what reads like a key goes. */
const ENV_KEY = /\b([A-Z][A-Z0-9_]*_KEY(?:_[A-Z0-9_]+)?=)(["']?)([A-Za-z0-9_.+/=-]{12,})/g
/** Amazon's secret keys hold slashes, so they look like a path. They are always 40 characters. */
const AWS = /(secret_?access_?key\\?["']?\s*[:=]\s*)(\\?["'`]?)([A-Za-z0-9/+]{40})(?![A-Za-z0-9/+=])/gi
/** `Authorization: Bearer …`, in a header, a command or code. */
const BEARER = /(authorization\\?["'`]?\s*[:=,]\s*)(\\?["'`]?(?:bearer|basic|token|apikey)\s+)([A-Za-z0-9_.~+/=-]{12,})/gi
/** postgres://user:password@host */
const LOGIN = /(\b[a-z][a-z0-9+.-]*:\/\/)([^\s:/@"'`<>]*:)([^\s@/"'`]{3,})(?=@)/gi
/** Server=db;User=sa;Password=…; the line programs use to reach a database. */
const CONNECTION = /(\b(?:server|host|data source|user(?: ?id)?|uid|database|initial catalog)\s*=[^;"'`\r\n]{1,200};(?:[^;"'`\r\n]{1,200};){0,20}?\s*(?:password|pwd)\s*=\s*)([^\s;"'`\\]{3,200})/gi
/** A password in quotes, with signs in it: "MyPassword123!". */
const QUOTED = /(api[_-]?key|secret|password|passwd|passphrase|token)(\\?["']?\s*[:=]\s*)(\\?["'`])([^\s"'`\\]{8,200})(?=\\?["'`])/gi
/** The same without quotes, at the end of a line (YAML, a note): password: MyPassword123! */
const LINE = /(password|passwd|passphrase)(\s*[:=]\s*)()([^\s"'`\\.;,]{8,200})(?=[ \t]*(?:\r?\n|$))/gi

const PLACEHOLDER = /^(your|my|the|an?|some|example|change|replace|insert|x{3})[-_.x]/i
const CODE = /^[A-Za-z_][\w-]*(?:[./][A-Za-z_][\w-]*)+[./]?$/
/** What everyone writes in an example address, and what a program fills in. */
const EXAMPLE_LOGIN = /^(?:pass(?:word|wd)?|pw|postgres|mysql|root|admin|user|secret|token|test|example|change-?me|x+|\*+|\.+)$|[$<>{}]/i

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

/**
 * A password people make up: letters, digits and a sign. Not a pattern or a template (brackets), an address, a mail
 * address, or a selector (#password2). Without a sign: a word with a number after it (Fluffy2019), only for something
 * that's called a password. And four words or more run together, the way passphrases are, none of them a word from a
 * screen or a message.
 */
function readsLikePassword(value: string, name: string): boolean {
  if (/[()[\]{}<>|]|:\/\//.test(value) || /^[#.@&$%:][\w-]+$/.test(value) || /^[\w.+-]+@[\w-]+(?:\.[\w-]+)+$/.test(value)) return false
  if (/[!@#$%^&*?~]/.test(value)) return /[A-Za-z]/.test(value) && /\d/.test(value)
  const pass = /^pass/i.test(name)
  if (pass && /^(?:[A-Z][a-z]+)+\d{2,}$/.test(value)) return true
  return (pass || /^secret$/i.test(name)) && /^(?:[A-Z][a-z]+){4,}\d*$/.test(value) && !/Pass|Token|Secret|Login|Sign|Error|Invalid|Required|Field|Input|Label|Placeholder|Button|Screen|View|Page|Title|Text/.test(value)
}

const GONE = '[secret removed]'

export function scrub(text: string): string {
  let out = hide(text)
  for (const re of KEYS) out = out.replace(re, GONE)
  out = out.replace(AWS, `$1$2${GONE}`)
  out = out.replace(LOGIN, (m, scheme: string, user: string, value: string) => EXAMPLE_LOGIN.test(value) ? m : `${scheme}${user}${GONE}`)
  out = out.replace(CONNECTION, (m, before: string, value: string) => EXAMPLE_LOGIN.test(value) || PLACEHOLDER.test(value) ? m : `${before}${GONE}`)
  out = out.replace(BEARER, (m, name: string, kind: string, value: string) =>
    !PLACEHOLDER.test(value) && (readsLikeKey(value, true, '') || /[A-Za-z0-9]{20}/.test(value)) ? `${name}${kind}${GONE}` : m)
  out = out.replace(ENV, (m, name: string, quote: string, value: string) => PLACEHOLDER.test(value) || CODE.test(value) ? m : `${name}${quote}${GONE}`)
  const key = (m: string, name: string, quote: string, value: string, at: number, all: string) =>
    readsLikeKey(value, quote !== '', all.slice(at + m.length, at + m.length + 1)) ? `${name}${quote}${GONE}` : m
  out = out.replace(ENV_KEY, key)
  out = out.replace(NAMED, (m, name: string, between: string, quote: string, value: string, at: number, all: string) => key(m, name + between, quote, value, at, all))
  for (const re of [QUOTED, LINE]) out = out.replace(re, (m, name: string, between: string, quote: string, value: string) => readsLikePassword(value, name) ? `${name}${between}${quote}${GONE}` : m)
  return out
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
