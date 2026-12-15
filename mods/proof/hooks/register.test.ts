import { expect, test } from 'claude-code/testing'
import { CHECK, CODE, CONTRACT, PUSH, SCRATCH, checkOf, line, masked } from './register'

test('the shown command starts at the check, and scratch files are not edits', async () => {
  expect(checkOf('cd /work/proj && npm run verify:core')).toBe('npm run verify:core')
  expect(checkOf('git status')).toBeUndefined()
  expect(checkOf('claude plugin test "$D" 2>&1 | tail -3; claude plugin validate x')).toBe('claude plugin test "$D"')
  expect(checkOf('npm test && git commit -m x')).toBe('npm test')
  // A `# fg` marker or a comment may come first; a `\`-continued check is one line.
  expect(checkOf('# fg\nnpm test')).toBe('npm test')
  expect(checkOf('\r\n  # note\r\n\r\nnpm test && git log')).toBe('npm test')
  expect(checkOf('npm test \\\n  --runInBand')).toBe('npm test --runInBand')
  expect(SCRATCH.test('D:\\work\\Temp\\claude\\x\\scratchpad\\a.py')).toBe(true)
  expect(SCRATCH.test('D:\\work\\app\\src\\a.ts')).toBe(false)
})

test('check commands are recognised, everyday commands are not', async () => {
  for (const c of ['npm run verify:core', 'npx vitest run', './gradlew testDebugUnitTest', 'uv run pytest -q', 'bash hooks/guard.test.sh', 'cd app && ./gradlew assembleDebug', 'claude plugin validate .'])
    expect(CHECK.test(c)).toBe(true)
  for (const c of ['git status', 'ls -la', 'cat package.json', 'echo test', 'npm install'])
    expect(CHECK.test(c)).toBe(false)
})

test('only code files count as edits; docs and config do not', async () => {
  for (const f of ['src/a.ts', 'App.kt', 'build.gradle.kts', 'hooks/guard.sh', 'x.py', 'C:\\r\\main.go'])
    expect(CODE.test(f)).toBe(true)
  for (const f of ['README.md', 'settings.json', 'config.toml', 'SKILL.md', '.gitignore', 'notes.txt'])
    expect(CODE.test(f)).toBe(false)
})

test('the line says in plain words whether code was tested after it changed', async () => {
  const check = { cmd: 'npm test', ok: true, at: 1_000 }
  expect(line(61_000, 500, check)).toBeUndefined()
  expect(line(61_000, 2_000, check)).toBe('⚠ untested: code changed after the last test (npm test passed 1m ago)')
  expect(line(61_000, 500, { ...check, ok: false })).toBe('✘ test failed: npm test (1m ago)')
  expect(line(5_000, 1_000, undefined)).toBe('⚠ untested: code changed and no test has run this session')
  expect(line(5_000, 0, undefined)).toBeUndefined()
})

// Turn-driven: stub the engine services, drive tool.call and turn.complete, assert what proof emits.
let clock = 0
function setup(on: (...a: never[]) => unknown, bash: { isError: boolean }) {
  const o = on as unknown as (n: string, h: (_: unknown, e: never) => unknown) => void
  o('clock.now', () => ({ value: clock }))
  o('turn.complete', (_, e: never) => e)
  o('turn.start', (_, e: never) => e)
  o('tool.run', (_, e: never) => ((e as { tool: string }).tool === 'Bash' ? { result: { isError: bash.isError }, isError: bash.isError } : { result: {} }))
}
const done = (extra = {}) => ({ text: 'x', answer: 'done', reason: 'answer', durationMs: 1_000_000, turnId: 't', ...extra }) as never
const edit = (f: string) => ({ tool: 'Edit', file_path: f }) as never
const bash = (command: string) => ({ tool: 'Bash', command }) as never

async function run($: any, on: any, steps: Array<[number, () => Promise<unknown>]>, ok = true, ev = done()) {
  setup(on, { isError: !ok })
  await $.turn.start({ turnId: 't' })
  for (const [t, f] of steps) {
    clock = t
    await f()
  }
  clock = 120_000
  return (await $.turn.complete(ev)) as { text?: string }
}

test('edit then passing test: silent', async ($, on) => {
  const r = await run($, on, [[10_000, () => $.tool.call(edit('src/a.ts'))], [20_000, () => $.tool.call(bash('npm test'))]])
  expect(r.text).toBe('x')
})

test('same untested state on the next turn with no new edit is silent', async ($, on) => {
  const r1 = await run($, on, [[10_000, () => $.tool.call(bash('npm test'))], [20_000, () => $.tool.call(edit('src/b.ts'))]])
  expect(r1.text).toBe('⚠ untested: code changed after the last test (npm test passed 2m ago)')
  const r2 = (await $.turn.complete(done())) as { text?: string }
  expect(r2.text).toBe('x')
})

test('passing test then edit: untested', async ($, on) => {
  const r = await run($, on, [[10_000, () => $.tool.call(bash('npm test'))], [20_000, () => $.tool.call(edit('src/a.ts'))]])
  expect(r.text).toBe('⚠ untested: code changed after the last test (npm test passed 2m ago)')
})

test('a test started in the background is not a pass', async ($, on) => {
  const bg = { tool: 'Bash', command: 'npm test', run_in_background: true } as never
  const r = await run($, on, [[10_000, () => $.tool.call(edit('src/a.ts'))], [20_000, () => $.tool.call(bg)]])
  expect(r.text).toBe('⚠ untested: code changed and no test has run this session')
})

test('a check whose exit status the call may not report is told apart from one it reports', async () => {
  for (const c of ['npm test | tail -3', 'npm test 2>&1 | tee out.log', 'cd app && npx vitest run | grep -c fail', 'npm test |& tail -3',
    'npm test \\\n  | tail -3', '# fg\nnpm test | tail -3', 'npm test; echo rc=$?', 'npm test 2>&1; echo "exit=$?"', 'npm test || true', 'npm test\necho done',
    'npm test && git log; echo x'])
    expect(masked(c)).toBe(true)
  for (const c of ['npm test', 'npx vitest run -t "a|b"', 'set -o pipefail; npm test | tail -3', 'npm test && git log --oneline | head -3', 'cat list.txt | head -1; npm test', 'git status | head',
    'npm test 2>&1', 'npm test\n# fg', '# fg\r\nnpm test\r\n', 'npm test \\\n  --runInBand'])
    expect(masked(c)).toBe(false)
})

test('a piped test that exits 0 is not a pass', async ($, on) => {
  const r = await run($, on, [[10_000, () => $.tool.call(edit('src/a.ts'))], [20_000, () => $.tool.call(bash('npm test | tail -3'))]])
  expect(r.text).toBe('⚠ untested: code changed and no test has run this session')
})

test('a test whose status a later command replaced is not a pass, so the push is refused', async ($, on) => {
  setup(on, { isError: false })
  clock = 10_000
  await $.tool.call(edit('src/a.ts'))
  clock = 20_000
  await $.tool.call(bash('npm test; echo rc=$?'))
  await $.tool.call(bash('# fg\nnpm test \\\n  | tail -3'))
  expect(await denyOf($.tool.call(bash('git push')))).toContain('no test has run')
})

test('a check a settings hook refused never ran, so it is not a failed test', async ($, on) => {
  let bounce = false
  setup(on, { isError: false })
  // A test's hooks are registered before its first `$` call, so a flag turns the refusal on.
  on('classic.PreToolUse', () => (bounce ? { deny: 'run it in the background' } : {}))
  clock = 10_000
  await $.tool.call(edit('src/a.ts'))
  clock = 20_000
  await $.tool.call(bash('npm test'))
  bounce = true
  clock = 30_000
  expect(((await $.tool.call(bash('npm test'))) as { isError?: boolean }).isError).toBe(true)
  expect(await denyOf($.tool.call(bash('git push')))).toBeUndefined()
})

test('failing test: test failed', async ($, on) => {
  const r = await run($, on, [[10_000, () => $.tool.call(bash('npm test'))]], false)
  expect(r.text).toBe('✘ test failed: npm test (2m ago)')
})

test('editing only a .md file is silent', async ($, on) => {
  const r = await run($, on, [[10_000, () => $.tool.call(edit('README.md'))]], true, done({ durationMs: 1 }))
  expect(r.text).toBe('x')
})

test('subagent turn is silent', async ($, on) => {
  const r = await run($, on, [[10_000, () => $.tool.call(edit('src/a.ts'))]], true, done({ agentId: 'sub' }))
  expect(r.text).toBe('x')
})

test('git push is told apart from other commands', async () => {
  for (const c of ['git push', 'git -C "C:/r/app" push -u origin b', 'cd x && git push origin main', 'npm test && git push'])
    expect(PUSH.test(c)).toBe(true)
  for (const c of ['git status', 'grep -n "git push" notes.md', 'gh pr create', 'git pull'])
    expect(PUSH.test(c)).toBe(false)
})

const denyOf = async (p: Promise<unknown>) => ((await p) as { deny?: string }).deny

test('a push after an untested code edit is refused', async ($, on) => {
  setup(on, { isError: false })
  clock = 10_000
  await $.tool.call(edit('src/a.ts'))
  clock = 20_000
  expect(await denyOf($.tool.call(bash('git push')))).toContain('⚠ untested: code changed and no test has run this session')
})

test('a push after a failed test is refused', async ($, on) => {
  setup(on, { isError: true })
  clock = 10_000
  await $.tool.call(bash('npm test'))
  expect(await denyOf($.tool.call(bash('git push')))).toContain('✘ test failed: npm test')
})

test('a failed test stored before a reload or resume still refuses the push', async ($, on) => {
  setup(on, { isError: false })
  on('state.get', (_, e: { key: string }) => ({
    value: e.key === 'lastCheck' ? { value: { cmd: 'npm test', ok: false, at: 1_000 }, version: 1 } : { value: 500, version: 1 },
  }))
  clock = 61_000
  expect(await denyOf($.tool.call(bash('git push')))).toContain('✘ test failed: npm test (1m ago)')
})

test('a push with no code edit, or after a passing test, goes through', async ($, on) => {
  setup(on, { isError: false })
  expect(await denyOf($.tool.call(bash('git push')))).toBeUndefined()
  clock = 10_000
  await $.tool.call(edit('src/a.ts'))
  clock = 20_000
  await $.tool.call(bash('npm test'))
  expect(await denyOf($.tool.call(bash('git push origin b')))).toBeUndefined()
})

// The done contract: what the model reads beside a prompt, by where the prompt came from.
const sent = [
  ['typed', { origin: { kind: 'composer' } }, true],
  ['typed mid-turn', { origin: { kind: 'composer' }, turnId: 't' }, true],
  ['from the phone', { origin: { kind: 'bridge' } }, true],
  ['claude -p', { origin: { kind: 'sdk' } }, false],
  ['a task notification', { origin: { kind: 'task-notification' } }, false],
  ['another session', { origin: { kind: 'peer' } }, false],
  ['a scheduled task', { origin: { kind: 'scheduled-trigger' } }, false],
  ['a slash command', { origin: { kind: 'composer' }, command: { name: 'compact', args: '' } }, false],
  ['a meta prompt', { origin: { kind: 'composer' }, isMeta: true }, false],
] as const
for (const [name, extra, gets] of sent)
  test(`the contract on a prompt ${name}: ${gets ? 'attached once' : 'none'}, other context kept`, async ($, on) => {
    let seen: readonly string[] | undefined
    const o = on as unknown as (n: string, h: (_: unknown, e: { text: string; context?: readonly string[] }) => unknown) => void
    o('prompt.submit', (_, e) => ((seen = e.context), { text: e.text, context: e.context }))
    await ($ as any).prompt.submit({ text: 'fix the login bug', wait: false, context: ['other'], ...extra })
    expect(seen).toEqual(gets ? ['other', CONTRACT] : ['other'])
  })
