import { describe, it, expect } from 'vitest'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import https from 'node:https'
import { execFileSync } from 'node:child_process'
import { startApp, scripted, env, money } from './helpers.js'
import { scrub, scrubAll } from '../src/security/scrub.js'
import { isPrivateHost, publicFetchBy, trustHost } from '../src/security/urls.js'
import { fileSecret } from '../src/security/secretFile.js'
import { secretMatches } from '../src/auth.js'
import { createServer } from '../src/server.js'
import { CanvasToolbox } from '../src/features/canvas.js'
import { decodeEntities } from '../src/features/web.js'
import { DataRepo } from '../src/store/dataRepo.js'
import { restoreTo } from '../src/runner.js'
import { SpritePreviewHost } from '../src/spritePreview.js'
import { Commands } from '../src/commands.js'

const dir = () => fs.mkdtempSync(path.join(os.tmpdir(), 'fix-'))
const write = (p: string, text = 'x') => { fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, text) }

describe('taking keys out leaves code alone', () => {
  it.each([
    "const token = localStorage.getItem('auth_token')", 'apiKey: import.meta.env.VITE_API_KEY,', 'const secret = crypto.randomUUID()',
    'password: passwordController.text', "token: 'auth_token_key'", 'token: ${{ secrets.GITHUB_TOKEN }}', 'const token = sha256Digest(input)',
    'API_KEY=process.env.API_KEY', 'API_KEY=your-api-key-here', 'TOKEN=$(cat token.txt)', 'task-management-dashboard-app', 'disk-usage-analyzer-tool-for-mac',
    "const headers = { Authorization: `Bearer ${token}` }",
    "Authorization: Bearer your-token-goes-here",
    "DATABASE_URL=postgres://user:password@localhost:5432/app",
    "DATABASE_URL=postgres://${DB_USER}:${DB_PASS}@db/app",
    "password: \"Vergeten? Tik hier\"",
    "password: \"PasswordFieldLabelText\"",
    "password: \"#password2\"",
    "token: \"https://example.com/oauth2/token?x=1\"",
    "password: \"^(?=.*[A-Z])(?=.*[0-9]).{8,}$\"",
    "STORAGE_KEY=rocket.shortlist.v2",
    "if (password != other1!) return",
    "password: \"me@example1.com\"",
    "secret: \"{{ vault.db1! }}\"",
    "git clone https://github.com/a/b.git",
    "let password = user1.password!",
    // Names of things after the same words, and what an example has.
    "secret: \"KubernetesSecretNameForPods\"", "const secret = \"clientSecret2024\"", "password: \"Step2\"", "secret: \"Production2024\"",
    "secret: \"sha256Digest\"", "Server=db;User=sa;Password=${DB_PASS};", "Server=db;User=sa;Password={0};", "Server=db;User=sa;Password=password;",
    "CSRFTOKEN=your-token-goes-here", "PGPASSWORD=$DB_PASSWORD psql",
  ])('%s', (l) => expect(scrub(l)).toBe(l))
  it.each([
    ['password: hunter2hunter2hunter2', 'password: [secret removed]'],
    ['"api_key": "a8f3k29dk20fk3k2"', '"api_key": "[secret removed]"'],
    ['token: abcdefghijklmnop1234', 'token: [secret removed]'],
    ['DB_PASSWORD=correct-horse-battery', 'DB_PASSWORD=[secret removed]'],
    ['API_KEY=9f8a7b6c5d4e3f2a1b0c', 'API_KEY=[secret removed]'],
    ['bot 1234567890:AAH4kd93kd0sLs93kdL2kd93kd0sLs93kdX end', 'bot [secret removed] end'],
    ['use sk-proj-a1B2c3D4e5F6g7H8 now', 'use [secret removed] now'],
    // The second report, 29 Dec: passwords people make up, and keys of other services.
    ["password = \"MyPassword123!\"", "password = \"[secret removed]\""],
    ["password: \"CorrectHorseBatteryStaple\"", "password: \"[secret removed]\""],
    ["password: MyPassword123!", "password: [secret removed]"],
    ["AWS_SECRET_ACCESS_KEY=wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", "AWS_SECRET_ACCESS_KEY=[secret removed]"],
    ["aws_access_key_id = AKIAIOSFODNN7EXAMPLE", "aws_access_key_id = [secret removed]"],
    ["Authorization: Bearer a8f3k29dk20fk3k2zz91", "Authorization: Bearer [secret removed]"],
    ["curl -H \"Authorization: Bearer abcdefghijklmnopqrstuvwx\" x", "curl -H \"Authorization: Bearer [secret removed]\" x"],
    ["DATABASE_URL=postgres://app:Gh7tKq2pLm@db.example.com:5432/app", "DATABASE_URL=postgres://app:[secret removed]@db.example.com:5432/app"],
    ["{\"password\":\"Aa1!Bb2@Cc3#Dd4$\",\"n\":1}", "{\"password\":\"[secret removed]\",\"n\":1}"],
    ["{\\\"password\\\": \\\"Aa1!Bb2@Cc3#Dd4$\\\"}", "{\\\"password\\\": \\\"[secret removed]\\\"}"],
    ["ENCRYPTION_KEY=9f8a7b6c5d4e3f2a1b0c", "ENCRYPTION_KEY=[secret removed]"],
    // In two pieces, so nobody takes this file for a leak.
    ["STRIPE_KEY=" + 'sk_li' + 've_51H8abcdEFGHijkl2345', "STRIPE_KEY=[secret removed]"],
    ["fly auth: " + 'fm2' + '_lJPECAAAAAAAAAexampleAAAA', "fly auth: [secret removed]"],
    ["slack " + 'xox' + 'b-123456789012-abcdefghijkl', "slack [secret removed]"],
    // The third, 31 Dec: a word with a number after it, and names without an underscore.
    ["password = \"Fluffy2019\"", "password = \"[secret removed]\""],
    ["password = \"Password123\"", "password = \"[secret removed]\""],
    ["password = \"Secret123\"", "password = \"[secret removed]\""],
    ["password: Fluffy2019", "password: [secret removed]"],
    ["{\\\"password\\\": \\\"BlueHorse77\\\"}", "{\\\"password\\\": \\\"[secret removed]\\\"}"],
    ["secret: \"CorrectHorseBatteryStaple\"", "secret: \"[secret removed]\""],
    ["Connection string: Server=db;User=sa;Password=reallyStrongPwd123;", "Connection string: Server=db;User=sa;Password=[secret removed];"],
    ["\"Data Source=db.example.com;Initial Catalog=app;User ID=sa;Pwd=Blue77\"", "\"Data Source=db.example.com;Initial Catalog=app;User ID=sa;Pwd=[secret removed]\""],
    ["PGPASSWORD=supersecretpassword psql -h db", "PGPASSWORD=[secret removed] psql -h db"],
  ])('%s', (l, out) => expect(scrub(l)).toBe(out))
  it('finds a quoted key inside a saved message', () => {
    expect(scrubAll({ text: 'set password = "hunter2hunter2hunter2"', n: 1, more: ['token = getToken(req)', null] }))
      .toEqual({ text: 'set password = "[secret removed]"', n: 1, more: ['token = getToken(req)', null] })
  })
})

describe('the connection key', () => {
  it('is never on disk, also not one an earlier version left there, and goes on working', () => {
    const file = path.join(dir(), '.rocket-secret'), key = 'k'.repeat(44)
    fs.writeFileSync(file, key)
    const s = fileSecret(file)
    expect(fs.readFileSync(file, 'utf8')).not.toContain(key)
    expect(fs.statSync(file).mode & 0o777).toBe(0o600)
    expect(secretMatches(key, s.get()!)).toBe(true)
    // What the file holds opens nothing.
    expect(secretMatches(fs.readFileSync(file, 'utf8'), s.get()!)).toBe(false)
    s.claim('n'.repeat(44))
    expect(fs.readFileSync(file, 'utf8')).not.toContain('nnnn')
    const again = fileSecret(file)
    expect([secretMatches('n'.repeat(44), again.get()!), secretMatches(key, again.get()!)]).toEqual([true, false])
  })

  it('given with the start of the program, it is a fingerprint in there too', () => {
    const s = fileSecret(path.join(dir(), 's'), 'g'.repeat(44))
    expect(s.get()).toMatch(/^sha256:/)
    expect(secretMatches('g'.repeat(44), s.get()!)).toBe(true)
  })

  it('asking to pair again and again stops reaching GitHub, and never keeps the owner out', async () => {
    const OWNER = 'gho_owner'.padEnd(40, 'o')
    let asked = 0
    const srv = createServer(fileSecret(path.join(dir(), 's')), { route: async () => ({ status: 200, body: {} }) }, { verifyOwner: async (t) => { asked++; return t === OWNER } })
    await new Promise<void>((r) => srv.server.listen(0, r))
    const claim = async (token: string, from: string) => (await fetch(`http://127.0.0.1:${(srv.server.address() as any).port}/claim`, { method: 'POST', headers: { 'x-github-token': token === 'owner' ? OWNER : token.padEnd(40, 'x'), 'x-rocket-secret': 'a'.repeat(40), ...(from ? { 'x-forwarded-for': from } : {}) } })).status
    try {
      expect(await claim('owner', '9.9.9.9')).toBe(200)
      for (let i = 0; i < 20; i++) expect(await claim('bad', '9.9.9.9')).toBe(401)
      expect(await claim('bad', '9.9.9.9')).toBe(429)
      expect(asked).toBe(21)
      expect(await claim('owner', '9.9.9.9')).toBe(200)
      expect(await claim('bad', '8.8.8.8')).toBe(401)
      // Where nobody says who's calling, one who keeps failing doesn't use up everyone's tries.
      for (let i = 0; i < 25; i++) expect(await claim('bad', '')).toBe(401)
    } finally { srv.server.close() }
  })
})

describe('addresses that lead inside', () => {
  const goes = (...at: string[]) => async () => at
  const get = (resolve: (host: string) => Promise<string[]>, url = 'https://a.example/x') => publicFetchBy(resolve)(url)

  it('are found by where the name goes, not by how it looks', async () => {
    await expect(get(goes('::1'))).rejects.toThrow(/private/)
    await expect(get(goes('93.184.216.34', '10.0.0.4'))).rejects.toThrow(/private/)
    await expect(get(goes('93.184.216.34'), 'https://[::1]/x')).rejects.toThrow(/private/)
    await expect(get(goes('93.184.216.34'), 'http://a.example/x')).rejects.toThrow(/https/)
    expect([isPrivateHost('[::ffff:7f00:1]'), isPrivateHost('::ffff:127.0.0.1'), isPrivateHost('localhost.'), isPrivateHost('::ffff:5db8:d822')]).toEqual([true, true, true, false])
  })
  it('a name nobody can look up goes nowhere', async () => {
    await expect(get(async () => { throw new Error('no name service') })).rejects.toThrow()
    await expect(get(goes())).rejects.toThrow()
  })
  it("Rocket's own gateway may be inside", async () => {
    trustHost('https://gateway.example/v1/')
    const was = globalThis.fetch
    globalThis.fetch = (async (u: string) => new Response(`went to ${u}`)) as typeof fetch
    try { expect(await (await get(goes('fdaa::1'), 'https://gateway.example/v1/x')).text()).toBe('went to https://gateway.example/v1/x') } finally { globalThis.fetch = was }
  })
  it('the name is looked up once, by the connection itself, and that address is the one it goes to', async () => {
    const d = dir()
    execFileSync('openssl', ['req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1', '-nodes', '-days', '2', '-subj', '/CN=a.example', '-keyout', path.join(d, 'k'), '-out', path.join(d, 'c')], { stdio: 'pipe' })
    const srv = https.createServer({ key: fs.readFileSync(path.join(d, 'k')), cert: fs.readFileSync(path.join(d, 'c')) }, (q, r) => {
      if (q.url === '/away') { r.writeHead(302, { location: 'https://moved.example/x', connection: 'close' }); return r.end() }
      r.end(`hello ${q.headers.host}`)
    }).listen(0, '127.0.0.1')
    await new Promise((r) => srv.once('listening', r))
    const port = (srv.address() as any).port, asked: string[] = []
    // For this test 127.0.0.1 counts as outside, and 10.x as inside.
    const f = publicFetchBy(async (h) => { asked.push(h); return h === 'moved.example' ? ['10.0.0.4'] : ['127.0.0.1'] }, { inside: (h) => h.startsWith('10.'), tls: { rejectUnauthorized: false } })
    try {
      expect(await (await f(`https://a.example:${port}/x`, { headers: { accept: 'text/plain' } })).text()).toBe(`hello a.example:${port}`)
      expect(asked).toEqual(['a.example'])
      // It sends the caller on to a name that leads inside.
      await expect(f(`https://a.example:${port}/away`)).rejects.toThrow(/private/)
      expect(asked.at(-1)).toBe('moved.example')
    } finally { srv.close(); srv.closeAllConnections() }
  })
})

describe('Canvas files copied into the project', () => {
  it('keep out of the protected places and out of links, like every other file the AI writes', async () => {
    const root = dir(), out = dir()
    write(path.join(root, '.rocket/rules.md'), 'OWNER')
    fs.symlinkSync(out, path.join(root, 'away'))
    const item = { id: 'i1', kind: 'file', title: 'a.txt', asset_ref: 'x', versions: [], added_by: 'agent' }
    const box = new CanvasToolbox({ items: [item] } as any, { projectDir: root, read: async () => Buffer.from('new') } as any)
    const copy = (p: string) => box.run('canvas_copy_to_project', { id: 'i1', path: p }).then(String, (e) => `refused: ${e.message}`)
    for (const p of ['.rocket/rules.md', '.github/workflows/x.yml', '/.rocket/hooks.json', 'away/x.txt', '../x.txt', 'sub/.git/config']) expect(await copy(p), p).toMatch(/refused/)
    expect(fs.readFileSync(path.join(root, '.rocket/rules.md'), 'utf8')).toBe('OWNER')
    expect(fs.readdirSync(out)).toEqual([])
    expect(await copy('/assets/a.txt')).toMatch(/copied to assets\/a\.txt/)
  })
})

describe('the preview', () => {
  it('never follows a link out of the site', async () => {
    const root = dir(), secret = path.join(dir(), 'secret.txt')
    write(secret, 'TOP'); write(path.join(root, 'index.html'), '<h1>Hi</h1>'); write(path.join(root, 'real.txt'), 'fine')
    fs.symlinkSync(secret, path.join(root, 'leak.txt')); fs.symlinkSync('real.txt', path.join(root, 'same.txt')); fs.symlinkSync(path.dirname(secret), path.join(root, 'folder'))
    const host = new SpritePreviewHost({ projectDir: () => root, logDir: dir() })
    let routed = 0
    const srv = createServer('s3cret', { route: async () => { routed++; return { status: 200, body: {} } } }, { preview: host })
    await new Promise<void>((r) => srv.server.listen(0, r))
    try {
      const { url } = await host.ensure('demo')
      const base = `http://127.0.0.1:${(srv.server.address() as any).port}`
      const cookie = (await fetch(base + url, { redirect: 'manual' })).headers.get('set-cookie')!.split(';')[0]
      const get = async (p: string) => { const r = await fetch(base + p, { headers: { cookie } }); return `${r.status} ${await r.text()}` }
      expect(await get('/')).toBe('200 <h1>Hi</h1>')
      expect(await get('/same.txt')).toBe('200 fine')
      expect(await get('/leak.txt')).toBe('404 Not found')
      expect(await get('/folder/secret.txt')).toBe('404 Not found')
      // The preview's cookie never opens Rocket itself.
      await get('/status'); await get('/projects/open')
      expect(routed).toBe(0)
    } finally { srv.server.close() }
  })
})

describe('what is saved', () => {
  it('a line cut off by a hard stop costs that line, and the next one is still saved whole', async () => {
    const t = await startApp({ model: () => scripted([]) })
    try {
      const month = new Date().toISOString().slice(0, 7), file = path.join(t.root, 'bc/rocket-data/usage', month, '1.jsonl')
      write(file, '{"usd":1.5}\n{"usd":2,"mod')
      const r = await t.call('GET', '/usage')
      expect([r.status, r.body.spentUsd]).toEqual([200, 1.5])
      const repo = new DataRepo(path.join(t.root, 'bc/rocket-data'))
      await repo.apply({ kind: 'usage', month, entry: { usd: 3 } })
      expect((await repo.readLines(`usage/${month}`)).map((l) => l.usd)).toEqual([1.5, 3])
    } finally { t.close() }
  })

  it('never goes outside its folder, and a refused one is not tried again at every save', async () => {
    const root = dir(), repo = new DataRepo(path.join(root, 'data'))
    for (const file of ['../out.json', '/etc/out.json', 'a/../../out.json', '.git/config']) {
      await expect(repo.apply({ kind: 'write_json', file, value: 1 })).rejects.toThrow(/outside/)
      await expect(repo.apply({ kind: 'write_bytes', file, b64: 'eA==' })).rejects.toThrow(/outside/)
    }
    expect(repo.pendingCount).toBe(0)
    expect(fs.existsSync(path.join(root, 'out.json'))).toBe(false)
    await repo.apply({ kind: 'write_json', file: 'projects/a/x.json', value: { ok: 1 } })
    expect(await repo.readJson('projects/a/x.json', null)).toEqual({ ok: 1 })
  })

  it('pages with an impossible character code are still read', () => {
    expect(decodeEntities('a &#999999999; &#x110000; &#65; &amp;')).toBe('a &#999999999; &#x110000; A &')
  })
})

describe('going back to an earlier version', () => {
  it('keeps settings in a folder of the app too, and nothing else there', async () => {
    const root = dir()
    const g = (...a: string[]) => execFileSync('git', a, { cwd: root, env, stdio: 'pipe' }).toString().trim()
    g('init', '-q', '-b', 'main')
    write(path.join(root, 'app/main.py'), 'one'); g('add', '-A'); g('commit', '-qm', 'first')
    const first = g('rev-parse', 'HEAD')
    for (const [f, x] of [['.gitignore', '.env\n.env.local\nnode_modules\nout/\n'], ['app/.env', 'KEY=1'], ['app/api/.env.local', 'KEY=2'], ['app/api/new.py', 'n'], ['app/main.py', 'two'], ['web/node_modules/x/.env', 'n'], ['out/.env', 'n'], ['web/a.js', 'a']]) write(path.join(root, f), x)
    g('add', '-A'); g('commit', '-qm', 'second')
    await restoreTo(root, first)
    const has = (f: string) => fs.existsSync(path.join(root, f))
    expect([fs.readFileSync(path.join(root, 'app/.env'), 'utf8'), fs.readFileSync(path.join(root, 'app/api/.env.local'), 'utf8'), fs.readFileSync(path.join(root, 'app/main.py'), 'utf8')]).toEqual(['KEY=1', 'KEY=2', 'one'])
    expect(['app/api/new.py', 'web', 'out', '.gitignore'].map(has)).toEqual([false, false, false, false])
    expect(g('status', '--porcelain')).toBe('')
    expect(g('ls-files')).toBe('app/main.py')
  })
  it('keeps the photos and files sent in the chat, and the settings file git leaves alone', async () => {
    const root = dir()
    const g = (...a: string[]) => execFileSync('git', a, { cwd: root, env, stdio: 'pipe' }).toString().trim()
    g('init', '-q', '-b', 'main')
    write(path.join(root, 'app.txt'), 'one'); write(path.join(root, 'gone.txt')); g('add', '-A'); g('commit', '-qm', 'first')
    const first = g('rev-parse', 'HEAD')
    fs.appendFileSync(path.join(root, '.git/info/exclude'), '/.rocket/files/\n')
    fs.rmSync(path.join(root, 'gone.txt'))
    for (const [f, x] of [['.gitignore', '.env\nnode_modules\n'], ['.env', 'KEY=1'], ['app.txt', 'two'], ['new.txt', 'n'], ['node_modules/a.js', 'a'], ['.rocket/files/app.zip', 'zip'], ['.rocket/attachments/photo.jpg', 'jpg'], ['.rocket/notes.md', 'n']]) write(path.join(root, f), x)
    g('add', '-A'); g('commit', '-qm', 'second')
    await restoreTo(root, first)
    const has = (f: string) => fs.existsSync(path.join(root, f))
    expect(fs.readFileSync(path.join(root, 'app.txt'), 'utf8')).toBe('one')
    expect([has('gone.txt'), has('new.txt'), has('.rocket/notes.md'), has('node_modules')]).toEqual([true, false, false, false])
    expect([has('.rocket/files/app.zip'), has('.rocket/attachments/photo.jpg'), has('.env')]).toEqual([true, true, true])
    // The older version didn't know .env: it still never gets saved with the app.
    expect(g('ls-files')).not.toMatch(/^\.env$/m)
    expect(g('status', '--porcelain')).toBe('')
  })
})

describe('"Delete all my data"', () => {
  it('leaves nothing of the owner on this computer', async () => {
    const logs = dir(), previews = dir()
    const host = new SpritePreviewHost({ projectDir: () => dir(), logDir: previews })
    const t = await startApp({ model: () => scripted([]), commands: new Commands({ logDir: logs }), previews: host, publicUrl: 'https://rocket.example' })
    try {
      const bc = path.join(t.root, 'bc')
      for (const f of ['pages/site/index.html', 'clone-abc/x', 'import-1.zip', 'files/f1/a.zip', 'alerts.json']) write(path.join(bc, f))
      write(path.join(logs, 'a.log')); write(path.join(previews, 'demo.log'))
      expect((await t.call('POST', '/data/wipe', { confirm: 'DELETE' })).status).toBe(200)
      expect(fs.readdirSync(bc).filter((f) => f !== 'windows.json')).toEqual([])
      expect([fs.existsSync(path.join(logs, 'a.log')), fs.existsSync(path.join(previews, 'demo.log'))]).toEqual([false, false])
      // And Rocket can be set up again right after.
      expect((await t.call('POST', '/data/open', { owner: 'me' })).status).toBe(200)
    } finally { t.close() }
  })
})

describe('a repository copied into the project', () => {
  it('keeps its own links and drops the ones that lead out of it', async () => {
    const t = await startApp({ listRepos: async () => ['me/lib'], model: () => scripted([() => ({ calls: [{ name: 'clone_repo', input: { repo: 'me/lib' } }] })]) })
    try {
      const work = dir(), g = (...a: string[]) => execFileSync('git', a, { cwd: work, env, stdio: 'pipe' })
      g('init', '-q', '-b', 'main'); write(path.join(work, 'src/a.txt'), 'A')
      fs.symlinkSync('src/a.txt', path.join(work, 'in.txt')); fs.symlinkSync('/etc/passwd', path.join(work, 'out.txt')); fs.symlinkSync('../../../..', path.join(work, 'up'))
      g('add', '-A'); g('commit', '-qm', 'x')
      execFileSync('git', ['clone', '-q', '--bare', work, path.join(t.root, 'me', 'lib.git')], { env })
      const { body } = await t.call('POST', '/quick-build', { slug: 'demo', message: 'copy me/lib in', ...money })
      await t.waitFor(body.jobId)
      const at = path.join(t.root, 'bc/projects/demo/lib')
      expect(fs.readFileSync(path.join(at, 'in.txt'), 'utf8')).toBe('A')
      expect(fs.readdirSync(at).sort()).toEqual(['in.txt', 'src'])
    } finally { t.close() }
  })
})
