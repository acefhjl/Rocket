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

const done = (p: Part[]) => p.filter((x) => x.state === 'done').length
const allDone = (p: Part[]) => p.length > 0 && done(p) === p.length

/**
 * A step says which part it belongs to (`part`, 1 is the first). Going on to a part that wasn't started ticks off the
 * ones it was on. Nobody has to remember to say so: on 29 Dec a run stood at "1 of 4 done" for seven minutes, with the
 * third part nearly finished, and then went to "4 of 4 done" at once. Undefined when nothing changes.
 */
export function movedOn(p: Progress | undefined, part: unknown, at: number): Progress | undefined {
  const i = Number(part) - 1
  if (!p || p.parts[i]?.state !== 'open') return undefined
  return { now: p.parts[i].title, at, parts: p.parts.map((x, j) => (j === i ? { ...x, state: 'doing' as const } : x.state === 'doing' && j < i ? { ...x, state: 'done' as const } : x)) }
}

/** The parts as the owner sees them while it still works: the last one is only finished when the reply is there. */
export const whileWorking = (parts: Part[]): Part[] => (allDone(parts) ? parts.map((x, i) => (i === parts.length - 1 ? { ...x, state: 'doing' as const } : x)) : parts)

/** And with the reply: when everything asked for is finished, so is the part it was on. */
export const atTheEnd = (parts: Part[], finished: boolean): Part[] => (finished ? parts.map((x) => (x.state === 'doing' ? { ...x, state: 'done' as const } : x)) : parts)

/** What the owner sees now, for the AI's own check of what it sent. `before`: what they saw until this call. */
export function progressLine(p: Progress, before?: Progress): string {
  if (!p.parts.length) return `The owner sees: "${p.now}".`
  const on = p.parts.findIndex((x) => x.state === 'doing')
  const sees = `The owner sees: "${p.now}", ${done(p.parts)} of ${p.parts.length} parts done${on >= 0 ? `, on part ${on + 1}, "${p.parts[on].title}"` : ''}.`
  const at = before ? done(p.parts) - done(before.parts) : 0
  if (at > 1) return `${sees} You ticked off ${at} parts at once: until now they saw nothing move, then all of it. Tick off each part in the moment it's finished, by giving the next part's number with your next command.`
  // A new line over the same part: often it's on the next part already.
  if (before && !allDone(p.parts) && before.now !== p.now && at === 0 && on >= 0 && before.parts[on]?.state === 'doing') return `${sees} Are you on another part by now? Then give its number with your next command.`
  return sees
}

/**
 * When the AI works on without saying where it is. `steps`: how many things it did since the owner last saw it move;
 * `was`: how many at the last look (it can do several at once).
 */
export function progressNudge(p: Progress | undefined, steps: number, was = steps - 1): string | undefined {
  const due = (at: (n: number) => boolean) => { for (let n = Math.max(0, was) + 1; n <= steps; n++) if (at(n)) return true; return false }
  if (!p) return due((n) => n === 4 || (n > 4 && n % 12 === 0))
    ? "Rocket: the owner can't see where you are yet. Call show_progress along with your next step: what you're doing now, and all parts of what they asked for." : undefined
  if (allDone(p.parts)) return due((n) => n % 6 === 0)
    ? 'Rocket: you ticked off every part, but you are still working. Call show_progress along with your next step: what you\'re doing now, and the parts as they really are.' : undefined
  if (!due((n) => n === 6 || n === 14 || n % 25 === 0)) return undefined
  const on = p.parts.findIndex((x) => x.state === 'doing')
  return on >= 0
    ? `Rocket: for ${steps} steps the owner has been seeing part ${on + 1} of ${p.parts.length}, "${p.parts[on].title}". Is it finished? Then give the next part's number with your next command. If you're still on it, go on.`
    : `Rocket: for ${steps} steps the owner has been seeing "${p.now}". Give the number of the part you're on with your next command, or call show_progress if the parts have changed.`
}

/** Commands still running in the background when the AI stops. */
export const stillGoing = (g: { about: string; ms: number }[]) => `Rocket: still running in the background: ${g.map((x) => `"${x.about}" (for ${Math.max(1, Math.round(x.ms / 60_000))} min)`).join(', ')}. When your reply ends, it's stopped. If the owner needs what comes out of it, do any other open part and use wait, then look at the result. If they don't (a server you started to look at something), write your reply again and it ends there.`

/** Calls that are about the owner's view, not steps of the work. */
export const isQuiet = (e: HarnessEvent) => (e.type === 'tool' || e.type === 'tool.start') && e.name === 'show_progress'
