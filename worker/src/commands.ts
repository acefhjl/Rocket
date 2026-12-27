import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import type { ChildProcess } from 'node:child_process'
import { spawnBash } from './previewAgent.js'

/**
 * The AI's commands on Rocket's own computer. A command that finishes answers with its output. One that doesn't is
 * handed back while it carries on, so the AI looks at it instead of sitting in front of it: on 26 Dec a compile waited
 * on its own lock for 20 minutes, printed nothing, and neither the AI nor the owner's message in between got through.
 */
export interface RunOptions {
  /** How long the AI expects it to take: it isn't handed back for its length before that. */
  minutes?: number
  /** The owner tapped Stop: the command ends at once. */
  signal?: AbortSignal
  /** True while a message from the owner waits to be read. */
  waiting?: () => boolean
}

interface Running { child: ChildProcess; pid: number; log?: fs.WriteStream }

const KEEP = 40_000
const SHOW = 20_000
const MAX_MINUTES = 60

export class Commands {
  /** Handed back and still going, by the job that started them. */
  private left = new Map<string, Set<Running>>()
  private n = 0
  private readonly o: { logDir: string; tickMs: number; quietMs: number; lookMs: number; graceMs: number }

  constructor(o: Partial<Commands['o']> = {}) {
    this.o = { logDir: path.join(os.tmpdir(), 'rocket-commands'), tickMs: 1000, quietMs: 3 * 60_000, lookMs: 5 * 60_000, graceMs: 5000, ...o }
  }

  run(job: string, cmd: string, cwd: string, o: RunOptions = {}): Promise<string> {
    const child = spawnBash(cmd, cwd)
    const r: Running = { child, pid: child.pid ?? 0 }
    const started = Date.now()
    const asked = Number(o.minutes)
    const lookMs = Number.isFinite(asked) && asked > 0 ? Math.min(asked, MAX_MINUTES) * 60_000 : this.o.lookMs
    let out = ''
    let quietSince = started
    let cpuThen = 0
    let printed = false
    return new Promise((resolve) => {
      let answered = false
      const answer = (text: string) => {
        if (answered) return
        answered = true
        clearInterval(ticker)
        resolve(text)
      }
      const keep = (b: Buffer) => {
        if (r.log) { r.log.write(b); return }
        if (answered) return
        out += b.toString()
        if (out.length > KEEP * 1.5) out = out.slice(-KEEP)
        printed = true
        quietSince = Date.now()
        cpuThen = groupCpu(r.pid)
      }
      child.stdout?.on('data', keep)
      child.stderr?.on('data', keep)

      const handBack = (why: string) => {
        const file = path.join(this.o.logDir, `${job.replace(/[^A-Za-z0-9-]/g, '').slice(0, 12)}-${++this.n}.log`)
        try {
          fs.mkdirSync(this.o.logDir, { recursive: true })
          fs.writeFileSync(file, out)
          r.log = fs.createWriteStream(file, { flags: 'a' })
          r.log.on('error', () => { /* a full disk: the command itself goes on */ })
        } catch { /* the same */ }
        this.track(job, r)
        answer(`still running after ${ago(Date.now() - started)}\n${out.slice(-SHOW)}\n[${why} It carries on by itself, and everything it prints goes to ${file}. ` +
          `Work out whether it's getting anywhere (that file, ps, the files it makes). If it is, do something useful meanwhile or wait for it with: tail --pid=${r.pid} -n 5 -f ${file}\n` +
          `If it isn't, stop it with: kill -- -${r.pid}\nthen find out why before you start it again. It ends with your reply.]`)
      }

      const ticker = setInterval(() => {
        const now = Date.now()
        if (o.signal?.aborted) { killGroup(r); return answer(`exit 137\n${out.slice(-SHOW)}\n[stopped by the owner]`) }
        if (now - started >= this.o.graceMs && o.waiting?.()) return handBack('The owner has sent a message, so this came back early: read it below and answer it first.')
        if (now - quietSince >= this.o.quietMs) {
          const cpu = groupCpu(r.pid)
          // Working without a word (one big compile) is fine until it's time to look; doing nothing isn't.
          if (cpu - cpuThen < ((now - quietSince) / 1000) * 0.05) return handBack(`It has printed nothing for ${ago(now - quietSince)} and is doing next to nothing: it's waiting for something or stuck.`)
          quietSince = now
          cpuThen = cpu
        }
        if (now - started >= lookMs) handBack(printed ? `It hasn't finished in ${ago(now - started)}.` : `It hasn't finished in ${ago(now - started)} and has printed nothing.`)
      }, this.o.tickMs)

      child.on('error', (e) => answer(`exit 127\n${e.message}`))
      child.on('close', (code) => { this.untrack(job, r); r.log?.end(); answer(`exit ${code ?? 1}\n${out.slice(-SHOW)}`) })
      // Something it started (a server) still holds its output open: that isn't a reason to wait.
      child.on('exit', (code) => setTimeout(() => {
        if (answered) return
        this.track(job, r)
        answer(`exit ${code ?? 1}\n${out.slice(-SHOW)}\n[something it started is still running; it ends with your reply, or stop it with: kill -- -${r.pid}]`)
      }, Math.min(1500, this.o.tickMs * 2)))
    })
  }

  /** The reply is over: whatever it left running ends too. */
  end(job: string) {
    for (const r of this.left.get(job) ?? []) killGroup(r)
    this.left.delete(job)
  }

  private track(job: string, r: Running) { this.left.set(job, (this.left.get(job) ?? new Set()).add(r)) }
  private untrack(job: string, r: Running) { this.left.get(job)?.delete(r) }
}

function killGroup(r: Running) {
  try { process.kill(-r.pid, 'SIGKILL') } catch { try { r.child.kill('SIGKILL') } catch { /* gone */ } }
}

function ago(ms: number): string {
  const s = Math.round(ms / 1000)
  return s < 90 ? `${s} second${s === 1 ? '' : 's'}` : `${Math.round(s / 60)} minutes`
}

/** Processor time (seconds) used so far by a command and everything it started. 0 where that can't be read. */
export function groupCpu(pgid: number): number {
  let ticks = 0
  let names: string[]
  try { names = fs.readdirSync('/proc') } catch { return 0 }
  for (const p of names) {
    if (!/^\d+$/.test(p)) continue
    try {
      const stat = fs.readFileSync(`/proc/${p}/stat`, 'utf8')
      // The name in brackets may hold spaces; the numbers come after it: state, parent, group, …, user, system, and the same of finished children.
      const f = stat.slice(stat.lastIndexOf(')') + 2).split(' ')
      if (Number(f[2]) === pgid) ticks += Number(f[11]) + Number(f[12]) + Number(f[13]) + Number(f[14])
    } catch { /* ended meanwhile */ }
  }
  return ticks / 100
}
