import fs from 'node:fs'
import path from 'node:path'
import { randomUUID } from 'node:crypto'
import { ToolInputError, type ToolSpec } from '../ai/tools.js'
import { know } from '../security/known.js'

/**
 * The owner's vault: passwords, keys and sign-ins the AI works with. The owner never fills in a page beforehand
 * (Demon, 31 Dec): the AI asks with ask_secret when it needs one, a private box pops up in the chat, and what's typed
 * there is kept for every later chat and app.
 *
 * It lives in one file on this computer that only Rocket's user can read: never in a project, in rocket-data, in a chat
 * or in the AI's prompt. The AI gets the name, and its commands get the value as an environment variable. The AI has
 * full control of this computer (the owner's choice), so this keeps a value out of what it reads and what is saved; it
 * can't be a wall against an AI set on finding it.
 */
export type SecretKind = 'secret' | 'login'
interface Item { name: string; label: string; kind: SecretKind; site?: string; user?: string; value: string; at: string; /** Apps published with it inside, with the owner's yes. */ shown?: string[] }

/** One box in a chat: what the AI asks for. It stays until it's answered, also when the run that asked is long over. */
export interface Ask { id: string; slug: string; threadId: string; name: string; label: string; kind: SecretKind; why: string; /** The page where the owner finds it. */ where?: string; site?: string; /** A code that works one time: used, never kept. */ once?: boolean; /** The run that asked: a code is no use to a later one. */ job?: string; /** The saved one didn't work. */ again?: boolean; at: string }

export const ASK_SECRET_TOOL: ToolSpec = {
  name: 'ask_secret',
  description: `Get a password, API key, token or sign-in from the owner. A private box pops up in their chat; they paste it there, and it's kept in their vault for every later chat and app. You get its name, not the value: a command that names it ($TELEGRAM_BOT_TOKEN) has it as an environment variable. This is the only way to ask for one: never have the owner type a password or key in a message, a file or a settings page, and never write a pretend one and leave the rest to them. Ask the moment you know you need it. What the vault already holds is listed below: use that without asking. One call for each key or sign-in.`,
  write: false, noAsk: true,
  input: { type: 'object', properties: {
    name: { type: 'string', description: 'The name you use it by, in capitals, the way the service calls it: TELEGRAM_BOT_TOKEN. For a sign-in (login: true) the start of the name: GITHUB gives you $GITHUB_USERNAME and $GITHUB_PASSWORD.' },
    label: { type: 'string', description: 'What it is, for the owner, in 2 to 6 everyday words: "Telegram bot token".' },
    why: { type: 'string', description: 'What you need it for, for the owner, in one short sentence: "So your bot can send the match results."' },
    where: { type: 'string', description: 'The exact https page where the owner finds or makes it, when you are sure of it.' },
    login: { type: 'boolean', description: 'true for a sign-in: the box asks for a user name (or email) and a password.' },
    site: { type: 'string', description: 'For a sign-in: the website it belongs to, "github.com".' },
    once: { type: 'boolean', description: 'true for a code that works one time (sent by text message or from an authenticator app): you can use it in this run and it is not kept.' },
    again: { type: 'boolean', description: 'true only when the saved one was refused: the owner sees that it didn\'t work and gives a new one.' },
  }, required: ['name', 'label', 'why'], additionalProperties: false },
}

const NAME = /^[A-Z][A-Z0-9_]{1,63}$/
/** Names that change how every command on this computer works. */
const TAKEN = /^(?:PATH|HOME|USER|LOGNAME|SHELL|PWD|OLDPWD|IFS|ENV|TERM|TZ|LANG|LANGUAGE|CI|PORT|HOST|HOSTNAME|TMPDIR|EDITOR|PAGER|PS\d|PROMPT_COMMAND|NODE_\w+|NPM_CONFIG_\w+|PYTHON\w+|PERL5\w+|RUBY\w+|JAVA_TOOL_OPTIONS|LC_\w+|LD_\w+|DYLD_\w+|BASH\w*|SHELLOPTS|ROCKET_\w+|SPRITE_\w+|FLY_\w*APP\w*|GIT_(?:SSH|CONFIG|EXEC|DIR|WORK|ASKPASS|PROXY|EDITOR|PAGER|TEMPLATE|INDEX|OBJECT)\w*|(?:HTTPS?|ALL|NO)_PROXY|SSL_CERT_\w+|CURL_CA_BUNDLE|REQUESTS_CA_BUNDLE|RUSTUP_HOME|CARGO_HOME|CARGO_TERM_COLOR|DEBIAN_FRONTEND)$/
const MOST_ITEMS = 200
const MOST_ASKS = 20
export const LONGEST_VALUE = 60_000

const words = (v: unknown, most: number) => String(v ?? '').replace(/[\s\p{Cc}\p{Cf}]+/gu, ' ').trim().slice(0, most)
const siteOf = (v: unknown) => words(v, 200).toLowerCase().replace(/^https?:\/\//, '').replace(/[/?#].*$/, '')
const varsOf = (i: { name: string; kind: SecretKind }) => (i.kind === 'login' ? [`${i.name}_USERNAME`, `${i.name}_PASSWORD`] : [i.name])
const named = (text: string, name: string) => new RegExp(`(?<![A-Za-z0-9_])${name}(?![A-Za-z0-9_])`).test(text)
/** "$GITHUB_USERNAME and $GITHUB_PASSWORD" */
export const asUsed = (i: { name: string; kind: SecretKind }) => varsOf(i).map((v) => `$${v}`).join(' and ')

/** What the owner typed, as it's used: a space or line break that came along with a paste isn't part of it. */
export function cleanValue(raw: unknown): string {
  if (typeof raw !== 'string') return ''
  const v = raw.replace(/\r\n/g, '\n').trim()
  return v.includes('\0') ? '' : v
}

export class Vault {
  private items: Item[] = []
  private open: Ask[] = []
  /** Codes that work one time, by the run they're for. */
  private codes = new Map<string, Item[]>()

  constructor(private readonly file: string, private readonly now: () => number = Date.now) {
    try {
      const s = JSON.parse(fs.readFileSync(file, 'utf8'))
      this.items = Array.isArray(s.items) ? s.items : []
      this.open = Array.isArray(s.asks) ? s.asks : []
    } catch (e) {
      // Not there yet. One that can't be read is set aside, never written over.
      if ((e as NodeJS.ErrnoException).code !== 'ENOENT') try { fs.renameSync(file, `${file}.unread`) } catch { /* it stays where it is */ }
    }
    this.known()
  }

  private known() { know(this, [...this.items, ...[...this.codes.values()].flat()].map((i) => ({ name: i.kind === 'login' ? `${i.name}_PASSWORD` : i.name, value: i.value, ...(i.user ? { user: i.user } : {}) }))) }

  private keep() {
    fs.mkdirSync(path.dirname(this.file), { recursive: true })
    fs.writeFileSync(`${this.file}.new`, JSON.stringify({ items: this.items, asks: this.open }), { mode: 0o600 })
    fs.renameSync(`${this.file}.new`, this.file)
    this.known()
  }

  /** For the phone: everything but the values. A saved value never leaves this computer again. */
  state() {
    return {
      items: [...this.items].sort((a, b) => a.label.localeCompare(b.label)).map(({ name, label, kind, site, user, at }) => ({ name, label, kind, at, ...(site ? { site } : {}), ...(user ? { user } : {}) })),
      asks: this.open,
    }
  }

  /** The AI wants one: a box for the owner, or the answer that it's already there. */
  ask(input: Record<string, any>, at: { slug: string; threadId: string; job: string }): { ask: Ask } | { have: string } {
    const name = words(input.name, 80).replace(/^\$/, '').replace(/[^A-Za-z0-9]+/g, '_').replace(/^_+|_+$/g, '').toUpperCase()
    const kind: SecretKind = input.login === true ? 'login' : 'secret'
    if (!NAME.test(name)) throw new ToolInputError('name has to be capital letters, digits and _ and start with a letter, like TELEGRAM_BOT_TOKEN')
    if (varsOf({ name, kind }).some((v) => TAKEN.test(v))) throw new ToolInputError(`${name} is a name this computer uses itself. Choose one that says what the key is for.`)
    const label = words(input.label, 60), why = words(input.why, 240)
    if (!label || !why) throw new ToolInputError('give label and why: the owner reads them in the box')
    const have = this.items.find((i) => i.name === name)
    if (have && have.kind === kind && input.again !== true && input.once !== true) return { have: `The vault already has this: ${have.label}. Use ${asUsed(have)} in a command. When the service refuses it, ask with again: true.` }
    const other = this.items.find((i) => i.name !== name && varsOf(i).some((v) => varsOf({ name, kind }).includes(v)))
    if (other || (have && have.kind !== kind)) throw new ToolInputError(`the vault already uses that name for "${(other ?? have)!.label}". Choose another name.`)
    let where: string | undefined
    try { const u = new URL(String(input.where ?? '')); if (u.protocol === 'https:' && !u.username && u.href.length < 600) where = u.href } catch { /* none */ }
    const site = siteOf(input.site)
    const ask: Ask = { id: randomUUID(), slug: at.slug, threadId: at.threadId, name, label, kind, why, at: new Date(this.now()).toISOString(),
      ...(where ? { where } : {}), ...(site ? { site } : {}), ...(input.once === true ? { once: true, job: at.job } : {}), ...(have && input.again === true ? { again: true } : {}) }
    this.open = [...this.open.filter((a) => !(a.name === name && a.slug === at.slug)), ask].slice(-MOST_ASKS)
    this.keep()
    return { ask }
  }

  find(id: string) { return this.open.find((a) => a.id === id) }

  /** The owner filled in a box. `job`: the run that's going, for a code that works one time. Gives every box that's answered by it. */
  fill(a: Ask, value: string, user: string, job?: string): Ask[] {
    if (a.once) { if (job) this.codes.set(job, [...(this.codes.get(job) ?? []).filter((i) => i.name !== a.name), { name: a.name, label: a.label, kind: a.kind, value, ...(user ? { user } : {}), at: new Date(this.now()).toISOString() }]) }
    else this.put({ name: a.name, label: a.label, kind: a.kind, value, user, site: a.site })
    // The same key can be asked for in two chats: once is enough.
    const over = this.open.filter((x) => x.id === a.id || (x.name === a.name && !a.once && !x.once))
    this.open = this.open.filter((x) => !over.includes(x))
    this.keep()
    return over
  }

  close(id: string) { this.open = this.open.filter((a) => a.id !== id); this.keep() }

  /** Saved or replaced. Its name stays, so whatever uses it goes on working. */
  put(i: { name: string; label?: string; kind?: SecretKind; value: string; user?: string; site?: string }): string | undefined {
    const old = this.items.find((x) => x.name === i.name)
    const kind = i.kind ?? old?.kind ?? 'secret'
    if (!NAME.test(i.name) || varsOf({ name: i.name, kind }).some((v) => TAKEN.test(v))) return 'That name can\'t be used.'
    if (!old && this.items.length >= MOST_ITEMS) return 'The vault is full. Delete something you don\'t need any more.'
    if (this.items.some((x) => x.name !== i.name && varsOf(x).some((v) => varsOf({ name: i.name, kind }).includes(v)))) return 'Another entry already uses that name.'
    const user = kind === 'login' ? words(i.user, 200) || old?.user : undefined
    const site = siteOf(i.site) || old?.site
    const next: Item = { name: i.name, label: words(i.label, 60) || old?.label || i.name, kind, value: i.value, at: new Date(this.now()).toISOString(), ...(user ? { user } : {}), ...(site ? { site } : {}) }
    this.items = [...this.items.filter((x) => x.name !== i.name), next]
    this.keep()
    return undefined
  }

  /** From the Vault page: the name comes from what the owner calls it. */
  add(i: { label: unknown; value: string; login?: boolean; user?: string; site?: string }): string | undefined {
    const label = words(i.label, 60)
    let base = label.replace(/[^A-Za-z0-9]+/g, '_').replace(/^_+|_+$/g, '').toUpperCase().slice(0, 50)
    if (!/^[A-Z]/.test(base)) base = base ? `KEY_${base}` : 'SAVED_KEY'
    const kind: SecretKind = i.login ? 'login' : 'secret'
    const free = (n: string) => NAME.test(n) && !varsOf({ name: n, kind }).some((v) => TAKEN.test(v) || this.items.some((x) => x.name === n || varsOf(x).includes(v)))
    let name = base
    for (let n = 2; !free(name) && n < 100; n++) name = `${base}_${n}`
    return this.put({ name, label, kind, value: i.value, user: i.user, site: i.site })
  }

  has(name: string) { return this.items.some((i) => i.name === name) }
  remove(name: string) { this.items = this.items.filter((i) => i.name !== name); this.keep() }

  /** What a command gets: only what it names, or what the AI says a script in it reads. Not every install script gets every key. */
  env(cmd: string, names: unknown, job?: string): Record<string, string> {
    const asked = Array.isArray(names) ? names.map((n) => String(n).replace(/^\$/, '')) : []
    const out: Record<string, string> = {}
    for (const i of [...this.items, ...(job ? this.codes.get(job) ?? [] : [])]) {
      if (!varsOf(i).some((v) => named(cmd, v)) && ![i.name, ...varsOf(i)].some((v) => asked.includes(v))) continue
      if (i.kind === 'login') { out[`${i.name}_USERNAME`] = i.user ?? ''; out[`${i.name}_PASSWORD`] = i.value }
      else out[i.name] = i.value
    }
    return out
  }

  /** The owner said yes to publishing an app with it inside. */
  shownIn(name: string, slug: string) { return !!this.byVar(name)?.shown?.includes(slug) }
  show(name: string, slug: string) { const i = this.byVar(name); if (i && !i.shown?.includes(slug)) { i.shown = [...(i.shown ?? []), slug]; this.keep() } }
  labelOf(name: string) { return this.byVar(name)?.label ?? name }
  private byVar(name: string) { return this.items.find((i) => i.name === name || varsOf(i).includes(name)) }

  /** What the AI knows about it, in every chat. */
  prompt(slug: string): string {
    const have = this.items.map((i) => `- ${asUsed(i)}: ${i.label}${i.kind === 'login' && i.site ? ` (sign-in for ${i.site})` : ''}`)
    const waiting = this.open.filter((a) => a.slug === slug).map((a) => `- ${a.name}: ${a.label}`)
    return [
      `The owner's vault holds the passwords and keys they gave you. ${have.length ? `It has:\n${have.join('\n')}` : 'It\'s empty so far.'}`,
      waiting.length ? `Asked for and not filled in yet (the box is still in the chat; don't ask again unless the owner wants to give it now):\n${waiting.join('\n')}` : '',
      `Whenever the work needs a password, key, token or sign-in that isn't there, call ask_secret; never ask for one in your reply. A command that names a variable gets it; for a script that reads it by itself, list the name in the command's secrets. Where a value would show up, you read [vault: NAME] instead: that's normal, it's there. Never print a value, take it apart or write it into code, a commit, the Canvas or anything the owner's visitors can load. An app that needs one while it runs reads it from .env, which git has to ignore: printf 'NAME=%s\\n' "$NAME" >> .env. When something can only work with a key inside the page itself, tell the owner that visitors could copy it.`,
    ].filter(Boolean).join('\n')
  }

  /** A run ended: its one-time codes are used up, and one it still waited for is no use any more. True when a box went away. */
  done(job: string): boolean {
    if (this.codes.delete(job)) this.known()
    if (!this.open.some((a) => a.job === job)) return false
    this.open = this.open.filter((a) => a.job !== job)
    this.keep()
    return true
  }
  forget(slug: string) { if (this.open.some((a) => a.slug === slug)) { this.open = this.open.filter((a) => a.slug !== slug); this.keep() } }
  wipe() {
    this.items = []; this.open = []; this.codes.clear()
    for (const f of [this.file, `${this.file}.new`, `${this.file}.unread`]) fs.rmSync(f, { force: true })
    this.known()
  }
}
