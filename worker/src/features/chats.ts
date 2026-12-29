import { STEERING, type HMessage } from '../ai/harness.js'

/** One chat of a project (projects/<slug>/chats.json in rocket-data). The first chat's id is the project slug. */
export interface ChatEntry {
  id: string
  project_slug: string
  title: string
  /** 'owner' typed it, 'ai' wrote it, 'draft' is Rocket's stand-in until the AI has named the chat (the phone sets this). */
  title_source?: string | null
  milestone_id?: string | null
  continued_from?: string | null
  continued_in?: string | null
  forked_from?: string | null
  /** 'main' for the app itself; a fork works on its own git branch. */
  branch: string
  summary?: string | null
  /** Compact: the older part of this chat, summed up in place (the phone shows it as one row and sends it instead). */
  compact_summary?: string | null
  /** The last message id that compact_summary covers. */
  compacted_through?: string | null
  /** Messages taken back by Edit or Regenerate: kept in the log, left out of the chat. */
  hidden?: string[]
  /** The AI model this chat works with and how hard it thinks (the phone sets both). */
  model?: string | null
  thinking?: string | null
  created_at: string
}
export interface ChatsFile { chats: ChatEntry[] }

/** A change to one chat: `set` goes onto the newest copy of it, `base` is the entry to start from when it isn't listed yet. */
export interface ChatOp { id: string; base: ChatEntry; set?: Partial<ChatEntry> }

/**
 * Chat changes on the newest chats.json. The phone writes that file too (names the owner typed), so the build
 * computer never saves its own whole copy over it.
 */
export function applyChatOps(f: ChatsFile, slug: string, ops: ChatOp[]): ChatsFile {
  const chats = [...(f.chats ?? [])]
  for (const op of ops) {
    const i = chats.findIndex((c) => c.id === op.id)
    const old = i >= 0 ? chats[i] : op.base
    const next = { ...old, ...op.set, ...(op.set?.hidden ? { hidden: [...new Set([...(old.hidden ?? []), ...op.set.hidden])] } : {}) }
    if (i >= 0) chats[i] = next
    else if (op.id === slug) chats.unshift(next)
    else chats.push(next)
  }
  return { ...f, chats }
}

/** The chats list always includes the project's first chat. */
export function withMain(f: ChatsFile, slug: string, at: string): ChatsFile {
  if (f.chats.some((c) => c.id === slug)) return f
  return { chats: [{ id: slug, project_slug: slug, title: 'First chat', branch: 'main', created_at: at }, ...f.chats] }
}

export function titleFor(f: ChatsFile, base: string, kind: 'continued' | 'fork'): string {
  const n = f.chats.filter((c) => (kind === 'fork' ? c.forked_from : c.continued_from)).length + 1
  return kind === 'fork' ? `Fork ${n} of ${base}` : `${base} (part ${n + 1})`
}

/** Owner/assistant turns sent by the phone, cleaned to plain history. */
export function cleanHistory(raw: unknown, max = 200): HMessage[] {
  if (!Array.isArray(raw)) return []
  const out: HMessage[] = []
  for (const r of raw.slice(-max)) {
    const role = (r as any)?.role
    const text = String((r as any)?.content ?? (r as any)?.text ?? '').slice(0, 40_000)
    if (!text) continue
    if (role === 'user') out.push({ role: 'user', provenance: 'owner', text })
    else if (role === 'assistant') out.push({ role: 'assistant', text } as HMessage)
  }
  return out
}

/**
 * An owner message as both sides know it. The phone adds a "📎 1 photo" line to what it shows, and keeps a message sent
 * while the AI worked as "Steering: …" (the saved history has that one inside the reply it was sent to). Comparing them
 * as they were made the AI forget everything it had read and done after each photo and each such message (26 Dec).
 */
const plainWords = (text: string) => text.split('\n').filter((l) => !l.startsWith('📎 ')).join('\n').trim()
/** How the phone starts a chat whose older part was summed up (Compaction.swift). */
export const SUMMED_UP = 'Summary of the earlier part of this chat'
const isSteering = (text: string) => text.startsWith('Steering: ') || text.startsWith(STEERING)
const isOwner = (m: HMessage): m is HMessage & { role: 'user' } => m.role === 'user' && m.provenance === 'owner' && !isSteering(m.text)

/**
 * The saved working history, when this is still the chat it was saved for. Messages this computer never got are added
 * to it; when the owner took back the latest ones (Edit, Try again), it goes back to before those. Undefined when it's
 * another chat now (Compact, a first message edited).
 */
export function continued(saved: HMessage[], owners: string[], phone: HMessage[], compacted = false): HMessage[] | undefined {
  // Summed up by the owner ("Sum it up"): the phone sends that summary and the newest messages, while the saved history
  // (summed up as well) still goes with all of them. It's the same chat when the newest ones are the same.
  if (compacted && phone[0]?.role === 'user' && phone[0].text.startsWith(SUMMED_UP) && !owners.some((t) => t.startsWith(SUMMED_UP))) {
    const rest = phone.slice(1), theirs = rest.filter(isOwner).map((m) => plainWords(m.text))
    const mine = owners.filter((t) => !isSteering(t)).map(plainWords)
    if (!theirs.length) return [...saved, ...rest]
    return continued(saved, mine.slice(-Math.min(20, theirs.length)), rest) ?? continued(saved, mine, rest)
  }
  const was = owners.filter((t) => !isSteering(t)).map(plainWords)
  const at = phone.flatMap((m, i) => (isOwner(m) ? [i] : []))
  const now = phone.filter(isOwner).map((m) => plainWords(m.text))
  // The latest 20 are enough: a very long chat loses its oldest messages on the way.
  const same = (i: number, j: number) => {
    const a = was.slice(Math.max(0, i - 20), i), b = now.slice(Math.max(0, j - 20), j)
    return a.length > 0 && a.length === b.length && a.every((t, k) => t === b[k])
  }
  for (let j = now.length; j > 0; j--) if (same(was.length, j)) return at[j] === undefined ? beforeTakenBack(saved, phone.slice(at[j - 1])) : [...saved, ...phone.slice(at[j])]
  const mine = saved.flatMap((m, i) => (isOwner(m) ? [i] : []))
  for (let back = 1; back < was.length; back++) {
    if (!same(was.length - back, now.length)) continue
    // An older message that was already summed up can't be taken out again.
    const first = mine[mine.length - back]
    return first ? saved.slice(0, first) : undefined
  }
  return undefined
}

/**
 * The latest message is still there, but one the owner sent while the AI worked on it was edited: back to before that one.
 * `phone`: the chat from the latest message on.
 */
function beforeTakenBack(saved: HMessage[], phone: HMessage[]): HMessage[] {
  const words = (text: string) => plainWords(text.slice(text.indexOf(': ') + 2)).split('\n\n(Attached ')[0].trim()
  const left = phone.filter((m) => m.role === 'user' && isSteering(m.text)).map((m) => words((m as { text: string }).text))
  for (let i = saved.findLastIndex(isOwner) + 1; i < saved.length; i++) {
    const m = saved[i]
    if (m.role !== 'user' || m.provenance !== 'owner' || !isSteering(m.text)) continue
    const k = left.indexOf(words(m.text))
    if (k < 0) return endedEarly(saved.slice(0, i))
    left.splice(0, k + 1)
  }
  return saved
}

/** The history of a reply that was stopped or failed, as a chat an AI service accepts: every tool call has a result, and it ends with a reply. */
export function endedEarly(h: HMessage[]): HMessage[] {
  const answered = new Set(h.flatMap((m) => (m.role === 'tool' ? [m.toolCallId] : [])))
  const out: HMessage[] = []
  for (let i = 0; i < h.length; i++) {
    const m = h[i]
    out.push(m)
    if (m.role !== 'assistant' || !m.toolCalls?.length) continue
    while (h[i + 1]?.role === 'tool') out.push(h[++i])
    for (const c of m.toolCalls) if (!answered.has(c.id)) out.push({ role: 'tool', toolCallId: c.id, toolName: c.name, result: 'Stopped before this finished.', isError: true })
  }
  const note = '(This reply was stopped before it was finished.)'
  return [...out, { role: 'assistant', text: note }]
}

export const forkBranch = (id: string) => `rocket-fork-${id.slice(0, 12)}`
export const FORK_BRANCH = /^rocket-fork-[a-z0-9-]{1,12}$/
