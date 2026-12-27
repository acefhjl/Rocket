import { describe, it, expect } from 'vitest'
import { bareRepo, startApp } from './helpers.js'

describe('an app that only runs on the iPhone (27 Dec: "See it" opened a page that said to ask for a web page)', () => {
  it('says so instead of starting a preview, and leaves web apps alone', async () => {
    const started: string[] = []
    const previews = { url: () => null, ensure: async (slug: string) => { started.push(slug); return { url: 'https://x.example/', created: true } }, sync: async () => {}, pause: async () => {} } as any
    const t = await startApp({ model: () => { throw new Error('no AI needed') }, previews })
    bareRepo(t.root, 'me', 'rocket-p-retold', { 'Game/native/ios/project.yml': 'options:\n  deploymentTarget:\n    iOS: "17.0"\ntargets:\n  Retold:\n    platform: iOS\n', 'Game/Cargo.toml': '[workspace]\n' })
    const opened = await t.call('POST', '/projects/open', { owner: 'me', repo: 'rocket-p-retold', slug: 'retold' })
    expect(opened.body).toMatchObject({ ok: true, iphoneOnly: true })
    expect((await t.call('POST', '/projects/retold/preview')).body).toEqual({ iphoneOnly: true })
    expect(started).toEqual([])
    expect((await t.call('POST', '/projects/open', { owner: 'me', repo: 'rocket-p-demo', slug: 'demo' })).body.iphoneOnly).toBe(false)
    expect((await t.call('POST', '/projects/demo/preview')).body.url).toBe('https://x.example/')
    expect(started).toEqual(['demo'])
    t.close()
  })
})
