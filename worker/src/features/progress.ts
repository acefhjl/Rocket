import type { HarnessEvent, Part } from '../ai/harness.js'
import { scrub } from '../security/scrub.js'

/**
 * Where a run is, for the owner. On 27 Dec a run of 5½ hours showed them 316 rows of commands, and nothing that said what
 * it was doing, how far it was or what was left: they asked four times and got no answer.
 */
export interface Progress { now: string; parts: Part[]; at: number }
/** The step it's on, from its start to its end (a test on a Mac can take half an hour). */
export interface NowStep { name: string; about?: string; target?: string; at: number }

const words = (v: unknown, most: number) => scrub(String(v ?? '').replace(/\s+/g, ' ').trim()).replace(/[.…]+$/, '').slice(0, most)

/** The show_progress call as the owner sees it; an error tells the AI what's missing. */
export function readProgress(input: Record<string, any>, before: Progress | undefined, at: number): Progress {
  const now = words(input.now, 100)
  const parts = (Array.isArray(input.parts) ? input.parts : []).flatMap((p): Part[] => {
    const title = words(typeof p === 'string' ? p : p?.title, 80)
    const state = p?.state === 'done' || p?.state === 'doing' ? p.state : 'open'
    return title ? [{ title, state }] : []
  }).slice(0, 30)
  if (!now) throw new Error('now is empty: say in a few everyday words what you are doing right now')
  // Only the line changed: the parts stay as they were.
  return { now, parts: parts.length ? parts : before?.parts ?? [], at }
}

/** "3 of 8 done", for the AI's own check of what it sent. */
export const progressLine = (p: Progress) => `The owner sees: "${p.now}"${p.parts.length ? `, ${p.parts.filter((x) => x.state === 'done').length} of ${p.parts.length} parts done` : ''}.`

/** When the AI works on without saying where it is. `steps`: how many things it did since it last did. */
export function progressNudge(p: Progress | undefined, steps: number): string | undefined {
  if (!p) return steps === 4 || (steps > 4 && steps % 12 === 0)
    ? "Rocket: the owner can't see where you are yet. Call show_progress along with your next step: what you're doing now, and all parts of what they asked for." : undefined
  if (p.parts.length && p.parts.every((x) => x.state === 'done')) return steps > 0 && steps % 6 === 0
    ? 'Rocket: the owner sees every part as done, but you are still working. Call show_progress along with your next step: what you\'re doing now, and the parts as they really are.' : undefined
  return steps > 0 && steps % 15 === 0
    ? `Rocket: for ${steps} steps the owner has been seeing "${p.now}". Call show_progress along with your next step if you're on something else now, or if a part is finished.` : undefined
}

/** Commands still running in the background when the AI stops. */
export const stillGoing = (g: { about: string; ms: number }[]) => `Rocket: still running in the background: ${g.map((x) => `"${x.about}" (for ${Math.max(1, Math.round(x.ms / 60_000))} min)`).join(', ')}. When your reply ends, it's stopped. If the owner needs what comes out of it, do any other open part and use wait, then look at the result. If they don't (a server you started to look at something), write your reply again and it ends there.`

/** Calls that are about the owner's view, not steps of the work. */
export const isQuiet = (e: HarnessEvent) => (e.type === 'tool' || e.type === 'tool.start') && e.name === 'show_progress'
