import fs from 'node:fs'
import path from 'node:path'

/**
 * How much each AI model really reads, kept on this computer. The phone sends it with each message, but doesn't know it
 * right after it was opened again, and a provider's list doesn't always say it (27 Dec: "128K" for a model that reads
 * 872K). Never a guess: undefined until someone told.
 */
interface Known { /** What the provider's list says. */ told?: number; /** What the service itself said when it turned a chat down. */ learned?: number; at?: number }
interface Which { id?: string; baseURL?: string }

const MONTH = 30 * 86_400_000
const sane = (n: unknown): n is number => typeof n === 'number' && Number.isFinite(n) && n >= 1000 && n <= 100_000_000

export class Windows {
  private readonly all = new Map<string, Known>()
  constructor(private readonly file: string, private readonly now: () => number = Date.now) {
    try { for (const [k, v] of Object.entries(JSON.parse(fs.readFileSync(file, 'utf8')) as Record<string, Known>)) this.all.set(k, { ...(sane(v?.told) ? { told: v.told } : {}), ...(sane(v?.learned) ? { learned: v.learned, at: Number(v.at) || 0 } : {}) }) } catch { /* none yet */ }
  }
  // OneProvider has two addresses for the same models.
  private key(c: Which, model: string) { return `${(c.id ?? '').replace(/^oneprovider.*$/, 'oneprovider')}|${model}` }
  private keep() {
    try {
      fs.mkdirSync(path.dirname(this.file), { recursive: true })
      fs.writeFileSync(`${this.file}.new`, JSON.stringify(Object.fromEntries(this.all)))
      fs.renameSync(`${this.file}.new`, this.file)
    } catch { /* it's known again at the next list */ }
  }

  told(c: Which, model: string, tokens: unknown) {
    const k = this.key(c, model), had = this.all.get(k)
    if (!sane(tokens) || had?.told === tokens) return
    this.all.set(k, { ...had, told: tokens })
    this.keep()
  }
  learned(c: Which, model: string, tokens: unknown) {
    if (!sane(tokens)) return
    const k = this.key(c, model)
    this.all.set(k, { ...this.all.get(k), learned: tokens, at: this.now() })
    this.keep()
  }
  /** What the model reads. `said`: what the phone or a list says right now. What the service itself said counts when it's less. */
  of(c: Which, model: string, said?: unknown): number | undefined {
    const had = this.all.get(this.key(c, model))
    const told = sane(said) ? said : had?.told
    const learned = had?.learned && this.now() - (had.at ?? 0) < MONTH ? had.learned : undefined
    return learned ? Math.min(told ?? learned, learned) : told
  }

  /** A provider's model list: what it says is remembered, and what it leaves out this time is filled in. */
  list(c: Which, raw: unknown): unknown {
    const rows = (raw as { data?: unknown })?.data
    if (!Array.isArray(rows)) return raw
    return { ...(raw as object), data: rows.map((m: any) => {
      if (typeof m?.id !== 'string') return m
      const said = [m.context_length, m.context_window, m.max_context_length, m.max_input_tokens, m.inputTokenLimit].map(Number).find(sane)
      this.told(c, m.id, said)
      const real = this.of(c, m.id, said)
      return real && real !== said ? { ...m, context_length: real } : m
    }) }
  }
}
