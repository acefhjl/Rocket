import fs from 'node:fs'
import path from 'node:path'
import { hashedSecret } from '../auth.js'
import type { SecretStore } from '../server.js'

/**
 * The connection key between the phone and this computer. The AI's own commands run on this computer too, so the
 * file only holds the key's fingerprint: enough to recognise the phone, useless to anyone who reads it.
 */
export function fileSecret(file: string, given: string | null = null): SecretStore {
  let kept = given === null ? null : hashedSecret(given)
  const write = (s: string) => {
    fs.mkdirSync(path.dirname(file), { recursive: true })
    fs.writeFileSync(`${file}.new`, s, { mode: 0o600 })
    fs.renameSync(`${file}.new`, file)
  }
  if (kept === null) {
    try { kept = fs.readFileSync(file, 'utf8').trim() || null } catch { /* not claimed yet */ }
    // Written by an earlier version: the key itself. The phone's key goes on working.
    if (kept !== null && hashedSecret(kept) !== kept) {
      kept = hashedSecret(kept)
      try { write(kept) } catch (e) { console.error(`connection key: ${(e as Error).message}`) }
    }
  }
  return {
    get: () => kept,
    claim: (s) => { kept = hashedSecret(s); write(kept) },
  }
}
