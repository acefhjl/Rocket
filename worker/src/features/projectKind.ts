import fs from 'node:fs/promises'
import path from 'node:path'
import type { Skill } from './skills.js'

/** What a project holds, read from its files: an iPhone app (and in which folder), a web app, both, or neither yet. */
export interface ProjectKinds { iphone?: string; web: boolean }

const SKIP = /^(node_modules|\.git|target|dist|build|Pods|DerivedData|vendor|\.next|\.rocket)$/
const WEB_PACKAGES = ['vite', 'next', 'react-dom', 'svelte', 'vue', 'astro', '@angular/core']
const PHONE_PACKAGES = ['expo', 'react-native', '@capacitor/ios']

export async function projectKinds(root: string): Promise<ProjectKinds> {
  let iphone: string | undefined
  let web = false
  let looked = 0
  const read = (f: string) => fs.readFile(f, 'utf8').catch(() => '')
  const walk = async (dir: string, depth: number): Promise<void> => {
    if (depth > 5 || looked++ > 2000) return
    const entries = await fs.readdir(dir, { withFileTypes: true }).catch(() => [])
    const here = path.relative(root, dir) || '.'
    for (const e of entries) {
      const full = path.join(dir, e.name)
      if (e.isDirectory()) {
        if (/\.(xcodeproj|xcworkspace)$/.test(e.name)) iphone ??= here
        continue
      }
      if (e.name === 'index.html' && depth <= 1) web = true
      else if (e.name === 'package.json') {
        const p = await read(full).then(JSON.parse).catch(() => ({}))
        const has = (names: string[]) => names.some((n) => p?.dependencies?.[n] ?? p?.devDependencies?.[n])
        if (has(PHONE_PACKAGES)) iphone ??= here
        else if (has(WEB_PACKAGES)) web = true
      } else if ((e.name === 'project.yml' && /platform:\s*\[?\s*iOS|^\s+iOS:/m.test(await read(full))) || (e.name === 'Package.swift' && /\.iOS\(/.test(await read(full)))
        || (e.name === 'pubspec.yaml' && /^\s+sdk:\s*flutter/m.test(await read(full)))) iphone ??= here
    }
    for (const e of entries) if (e.isDirectory() && !SKIP.test(e.name) && !/\.(xcodeproj|xcworkspace)$/.test(e.name)) await walk(path.join(dir, e.name), depth + 1)
  }
  await walk(root, 0)
  return { ...(iphone ? { iphone } : { iphone: undefined }), web }
}

/** Rocket's own guides for the other kind of app stay off the list (a web guide was read for an iPhone fix, 26 Dec). The owner's own skills always show. */
export function skillsForWork(skills: Skill[], k: ProjectKinds): Skill[] {
  if (!k.iphone && !k.web) return skills
  return skills.filter((s) => {
    const f = s.scope === 'builtin' ? s.meta.metadata?.for : undefined
    return f === 'web' ? k.web : f === 'iphone' ? !!k.iphone : true
  })
}

/** Where a copied-in repository came from (folder → owner/name), kept with the project. */
export const SOURCES = '.rocket/sources.json'
export async function sourcesOf(projectDir: string): Promise<Record<string, string>> {
  try {
    const j = JSON.parse(await fs.readFile(path.join(projectDir, SOURCES), 'utf8'))
    return Object.fromEntries(Object.entries(j ?? {}).filter((e): e is [string, string] => typeof e[1] === 'string' && /^[\w.-]+\/[\w.-]+$/.test(e[1])))
  } catch { return {} }
}
export async function noteSource(projectDir: string, folder: string, repo: string): Promise<void> {
  const all = { ...(await sourcesOf(projectDir)), [folder]: repo }
  await fs.mkdir(path.join(projectDir, '.rocket'), { recursive: true })
  await fs.writeFile(path.join(projectDir, SOURCES), JSON.stringify(all, null, 1) + '\n')
}

/**
 * How an iPhone app gets built and tried. Without it the AI spent half an hour putting an .ipa together on Linux from
 * downloaded parts, checked it against a pretend file picker, and the owner found out on their phone that it didn't work.
 */
export function iphonePrompt(k: ProjectKinds, sources: Record<string, string>, gitAddress: (owner: string, repo: string) => string): string {
  if (!k.iphone) return ''
  const folder = k.iphone.split('/')[0]
  const from = sources[folder]
  const where = from ? `${folder}/ was copied from the owner's repository ${from}, and its workflow builds the app on the Mac.`
    : `The workflow that builds it on the Mac is in the app's own repository${folder === '.' ? '' : `, which ${folder}/ was copied from`} (list_repos shows the owner's). If there isn't one yet, make the repository and the workflow.`
  const address = from ? gitAddress(from.split('/')[0], from.split('/')[1]) : gitAddress('OWNER', 'NAME')
  return `# This project's iPhone app (${k.iphone})
It can only be built and run on a Mac, and the owner's GitHub has one. Never try to build it on this Linux computer: no Swift toolchains, iPhone SDKs, linkers or signing tools. The parts that aren't Swift (Rust, JavaScript) can be checked here.
To build it: make the change in the project's files. ${where} Clone that repository to a folder under /tmp (git clone ${address}; clone and push both work without a sign-in), copy your changed files over, commit, push, and follow the run. While you wait, print a line at every check. Then download the .ipa it made and send_file it. That is all part of the job; don't ask first.
When the owner says something doesn't work, or you change what happens after a tap: have the same Mac run do on the iPhone simulator exactly what the owner did, start to finish, with a UI test (XCUITest: open the app, tap, pick the file, come back), and check what is on the screen afterwards. Look at its screenshot yourself. Send the .ipa when that passes.
A test with a pretend version of an iPhone part (a made-up file picker) shows nothing about the real one, so never report it as tested. If you couldn't try the real thing on the simulator, say so in the first sentence of your reply.`
}
