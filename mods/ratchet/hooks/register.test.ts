import { expect, test } from 'claude-code/testing'
import { CORRECTION, NOT_OWNER, bump, count, headingsOf, list, notice } from './register'

test('prefilter catches corrections and skips plain asks', async () => {
  for (const t of ["No, use the other file", "don't add a README", 'stop doing that', 'you did it again', 'I told you twice', 'that is wrong'])
    expect(CORRECTION.test(t)).toBe(true)
  for (const t of ['add a login page', 'what does this function do?', 'looks great, ship it'])
    expect(CORRECTION.test(t)).toBe(false)
})

test('headings come from ## lines only; the third bump hits', async () => {
  expect(headingsOf('# Top\n## Git Workflow\ntext\n### sub\n## Ratchet (added 2026-09-01)\n')).toEqual(['Git Workflow', 'Ratchet (added 2026-09-01)'])
  let s = { counts: {} as Record<string, number> }
  const hits: boolean[] = []
  for (let i = 0; i < 4; i++) {
    const r = bump(s, 'Git Workflow')
    s = r.store
    hits.push(r.hit)
  }
  expect(hits).toEqual([false, false, true, false])
  expect(list(s)).toContain('! 4  Git Workflow')
  expect(notice('X')).toContain('hook')
})

test('a correction prompt is classified, counted in the store, and notices at 3', async ($, on) => {
  let stored = ''
  const logs: string[] = []
  on('env.get', (_, e) => ({ value: e.name === 'USERPROFILE' ? '/home/t' : undefined }))
  on('fs.read', (_, e) => ({ value: e.path.endsWith('CLAUDE.md') ? '## Git Workflow\n## Verification\n' : stored || '{"counts":{}}' }))
  on('fs.stat', () => ({ value: { kind: 'file', size: stored.length, mtimeMs: 0, isLink: false, version: stored.length } }))
  on('fs.write', (_, e) => {
    stored = e.text
    return { value: { isSet: true, version: stored.length } }
  })
  on('model.classify', () => ({ value: 'Git Workflow' }))
  on('ui.log', (_, e) => {
    logs.push(e.text)
    return { value: undefined }
  })
  on('ui.toast', () => ({ value: undefined }))
  on('prompt.submit', (_, e) => ({ text: e.text }))
  on('command.register',() => ({ value: { command: 'ratchet' } }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  for (let i = 0; i < 3; i++) {
    await $.prompt.submit({ text: "no, don't commit that", origin: { kind: 'composer' } } as never)
    for (let k = 0; k < 500; k++) await Promise.resolve()
  }
  expect(JSON.parse(stored).counts['Git Workflow']).toBe(3)
  expect(JSON.parse(stored).examples['Git Workflow']).toEqual(Array(3).fill("no, don't commit that"))
  expect(logs.some(l => l.includes('Git Workflow') && l.includes(`"no, don't commit that"`))).toBe(true)
})

test('excerpts are one line of at most 120 characters, the last 5 per heading, and older stores still load', async () => {
  let s = { counts: { Old: 2 } } as Parameters<typeof bump>[0]
  for (let i = 0; i < 6; i++) s = bump(s, 'Verification', `fix ${i}\n` + 'x'.repeat(200)).store
  const kept = s.examples?.['Verification'] ?? []
  expect(kept.length).toBe(5)
  expect(kept[0]?.startsWith('fix 1 x')).toBe(true)
  expect(kept.every(x => x.length === 120 && !x.includes('\n'))).toBe(true)
  expect(list(s)).toContain('    "fix 5 x')
  expect(list(s)).toContain('  2  Old')
})

test('a count another session wrote between read and write is kept, not overwritten', async () => {
  let file = JSON.stringify({ counts: { A: 1 } })
  let version = 1
  let raced = false
  const $ = {
    env: { get: async () => '/home/t' },
    fs: {
      read: async () => file,
      stat: async () => ({ version }),
      write: async (_: string, data: string, o: { ifVersion: number }) => {
        // The first attempt loses: another session counts "B" after this one read the file.
        if (!raced) {
          raced = true
          file = JSON.stringify({ counts: { A: 1, B: 1 } })
          version++
        }
        if (o.ifVersion !== version) return { isSet: false }
        file = data
        version++
        return { isSet: true }
      },
    },
  }
  const r = await count($ as never, 'A', 'no')
  expect(r?.store.counts).toEqual({ A: 2, B: 1 })
  expect(JSON.parse(file).counts).toEqual({ A: 2, B: 1 })
})

test("Orca's own text and mail from other agents are not the owner's corrections", async ($, on) => {
  const asked: string[] = []
  on('env.get', (_, e) => ({ value: e.name === 'USERPROFILE' ? '/home/t' : undefined }))
  on('fs.read', (_, e) => ({ value: e.path.endsWith('CLAUDE.md') ? '## Routing\n' : '{"counts":{}}' }))
  on('model.classify', (_, e) => {
    asked.push(JSON.stringify(e))
    return { value: 'none' }
  })
  on('prompt.submit', (_, e) => ({ text: e.text }))
  on('command.register', () => ({ value: { command: 'ratchet' } }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const submit = async (text: string) => {
    await $.prompt.submit({ text, origin: { kind: 'composer' } } as never)
    for (let k = 0; k < 500; k++) await Promise.resolve()
  }
  const orca = [
    "[Orca rules update: the instructions below replace all earlier ones.]\n\n- Don't ask how to check in.\n\nbuild it",
    "[Your SOUL.md was updated; this replaces your earlier standing instructions.]\n\n# Bot\n\n- Never push.\n\nbuild it",
    "[Your MEMORY.md changed outside this chat since you last saw it.]\n\n- don't push\n\nbuild it",
    '──── From: WORKER_1 (worker_1) (status) ────\nSubject: done\nThe test was wrong again.',
  ]
  for (const t of orca) {
    expect(NOT_OWNER.test(t)).toBe(true)
    await submit(t)
  }
  expect(asked.length).toBe(0)
  await submit("no, don't use Orca's [Orca] tag there")
  await submit("[Your button] is wrong again")
  expect(asked.length).toBe(2)
})
