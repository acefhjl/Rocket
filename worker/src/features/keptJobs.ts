import fs from 'node:fs'
import path from 'node:path'

/**
 * Runs, kept on disk. They were only in memory: once this computer slept or was updated, the phone asked how last
 * night's run ended and got "no such job", so it showed an old memory count and a plain "Finished" (27 Dec).
 */
const NAME = /^[0-9a-f-]{36}$/
const MOST = 40

export class KeptJobs<J extends { id: string; slug: string; status: string }> {
  constructor(private readonly dir: string) {}
  private file(id: string) { return path.join(this.dir, `${id}.json`) }

  keep(job: J) {
    if (!NAME.test(job.id)) return
    try {
      fs.mkdirSync(this.dir, { recursive: true })
      fs.writeFileSync(`${this.file(job.id)}.new`, JSON.stringify({ ...job, inbox: undefined, waiting: undefined }), { mode: 0o600 })
      fs.renameSync(`${this.file(job.id)}.new`, this.file(job.id))
    } catch { /* the run matters more than its note */ }
  }
  read(id: string): J | undefined {
    if (!NAME.test(id)) return undefined
    try { const j = JSON.parse(fs.readFileSync(this.file(id), 'utf8')); return j?.id === id ? j as J : undefined } catch { return undefined }
  }
  private ids() { try { return fs.readdirSync(this.dir).flatMap((f) => (f.endsWith('.json') ? [f.slice(0, -5)] : [])).filter((x) => NAME.test(x)) } catch { return [] } }

  /** At the start: the newest are kept, and the ones that were still going when the program ended are given back. */
  cutOff(): J[] {
    const age = (id: string) => { try { return fs.statSync(this.file(id)).mtimeMs } catch { return 0 } }
    const ids = this.ids().sort((a, b) => age(b) - age(a))
    for (const id of ids.slice(MOST)) fs.rmSync(this.file(id), { force: true })
    return ids.slice(0, MOST).flatMap((id) => { const j = this.read(id); return j && (j.status === 'running' || j.status === 'queued') ? [j] : [] })
  }
  forget(slug: string) { for (const id of this.ids()) if (this.read(id)?.slug === slug) fs.rmSync(this.file(id), { force: true }) }
}
