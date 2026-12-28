import { timingSafeEqual, createHash } from 'node:crypto'

const HASHED = /^sha256:[0-9a-f]{64}$/

/** What may be kept of a secret on disk: enough to recognise it, not enough to use it. */
export function hashedSecret(s: string): string {
  return HASHED.test(s) ? s : 'sha256:' + createHash('sha256').update(s).digest('hex')
}

/** The phone sends the connection secret in a header; compared in constant time (rule 2). `expected` may be hashed. */
export function secretMatches(given: string | undefined | string[], expected: string | undefined): boolean {
  if (!expected || typeof given !== 'string') return false
  const a = createHash('sha256').update(given).digest()
  const b = Buffer.from(hashedSecret(expected).slice('sha256:'.length), 'hex')
  return timingSafeEqual(a, b)
}

/** Approvals carry request id, expiry and a hash of the exact action (rule 54). */
export interface ApprovalRequest { requestId: string; expiresAt: number; actionHash: string; deletesData: boolean }

export function actionHash(action: unknown): string {
  return createHash('sha256').update(JSON.stringify(action)).digest('hex')
}

export function checkApproval(req: ApprovalRequest | undefined, reply: { requestId: string; actionHash: string; fromLockScreen: boolean }, now: number):
  { ok: true } | { ok: false; reason: string } {
  if (!req || req.requestId !== reply.requestId) return { ok: false, reason: 'unknown request' }
  if (now > req.expiresAt) return { ok: false, reason: 'expired' }
  if (req.actionHash !== reply.actionHash) return { ok: false, reason: 'the action changed since you were asked' }
  if (req.deletesData && reply.fromLockScreen) return { ok: false, reason: 'deleting data can only be approved inside the app' }
  return { ok: true }
}
