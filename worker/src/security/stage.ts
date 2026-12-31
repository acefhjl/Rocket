import fs from 'node:fs/promises'
import path from 'node:path'
import { holds, knowsAny } from './known.js'

/** A file that stays on this computer, and what's written in it. */
export interface LeftOut { file: string; names: string[] }

const MOST_BYTES = 5_000_000

/**
 * `git add -A`, without the files a value from the owner's vault is written in: a version goes to GitHub and stays in
 * its history for good. The file itself stays where it is, so the app goes on working with it.
 */
export async function stageAll(dir: string, g: (args: string[]) => Promise<string>): Promise<LeftOut[]> {
  await g(['add', '-A'])
  if (!knowsAny()) return []
  const out: LeftOut[] = []
  for (const file of (await g(['diff', '--cached', '--name-only', '-z', '--no-renames', '--diff-filter=ACM'])).split('\0').filter(Boolean)) {
    const full = path.join(dir, file)
    try {
      const st = await fs.lstat(full)
      if (!st.isFile() || st.size > MOST_BYTES) continue
      const names = holds(await fs.readFile(full, 'utf8'))
      if (names.length) out.push({ file, names })
    } catch { /* gone meanwhile */ }
  }
  if (!out.length) return out
  await g(['reset', '-q', '--', ...out.map((o) => o.file)])
  // A new file is left alone from now on; one that has versions keeps them, and only this change stays here.
  const known = new Set((await g(['ls-files', '-z', '--', ...out.map((o) => o.file)])).split('\0'))
  const exclude = path.join(dir, '.git', 'info', 'exclude')
  const cur = await fs.readFile(exclude, 'utf8').catch(() => '')
  const add = out.filter((o) => !known.has(o.file)).map((o) => `/${o.file.replace(/([\\*?[\]])/g, '\\$1')}`).filter((l) => !cur.split('\n').includes(l))
  if (add.length) {
    await fs.mkdir(path.dirname(exclude), { recursive: true })
    await fs.writeFile(exclude, `${cur}${cur && !cur.endsWith('\n') ? '\n' : ''}${add.join('\n')}\n`)
  }
  return out
}

/** Whether there's anything to save after stageAll (a file it left out still shows as changed). */
export const staged = async (g: (args: string[]) => Promise<string>) => !!(await g(['diff', '--cached', '--name-only']))

/** For the end of a reply, so the owner isn't surprised that it isn't on GitHub. */
export function leftOutLine(left: LeftOut[]): string {
  if (!left.length) return ''
  const files = left.map((l) => l.file)
  const list = files.length === 1 ? files[0] : `${files.slice(0, -1).join(', ')} and ${files.at(-1)}`
  return `Rocket kept ${list} on its own computer and out of GitHub, because something from your vault is written in ${files.length === 1 ? 'it' : 'them'}.`
}
