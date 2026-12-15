import type { Register } from 'claude-code'
import type { Check } from '../types'

// A "check" is a command whose pass/fail is evidence: tests, type checks, lints, builds, validators.
export const CHECK =
  /(^|[;&|\s])(npm\s+(run\s+)?(test|verify[\w:-]*|lint|typecheck|build|check)\b|npx\s+(vitest|jest|tsc|eslint|playwright\s+test)\b|tsc\b|vitest\b|jest\b|pytest\b|uv\s+run\s+(pytest|ruff|mypy)\b|ruff\s+check\b|mypy\b|\.\/gradlew\s+\S*(test|assemble|build|check|lint)\w*|gradlew(\.bat)?\s+\S*(test|assemble|build|check|lint)\w*|bash\s+\S*\.test\.sh\b|cargo\s+(test|check|build)\b|go\s+test\b|claude\s+plugin\s+(validate|test)\b)/

// Only code needs a test after it changes; docs and config edits are not tracked.
export const CODE = /\.(tsx?|[cm]?jsx?|py|kts?|java|gradle|sh|rs|go|swift|cs|rb|php|c|cc|cpp|h|sql)$/i

export const ago = (ms: number): string =>
  ms < 60_000 ? `${Math.max(1, Math.round(ms / 1000))}s ago` : ms < 3_600_000 ? `${Math.round(ms / 60_000)}m ago` : `${Math.round(ms / 3_600_000)}h ago`

// Throwaway files (session scratchpad, temp) are not edits that need a check.
export const SCRATCH = /[\\/](Temp|tmp)[\\/]|scratchpad/i

// The command's lines of code: `\`-continued lines joined; blank lines and `#` comments (a `# fg` marker) dropped.
const lines = (command: string): string[] =>
  command.replace(/\s*\\\r?\n\s*/g, ' ').split('\n').map(l => l.trim()).filter(l => l && !l.startsWith('#'))

// The check part of a command, from where the check starts (drops a leading `cd x &&`).
export const checkOf = (command: string): string | undefined => {
  const first = lines(command)[0] ?? ''
  const m = CHECK.exec(first)
  // Keep only the check itself: stop at the next pipe, `;`, `&&`, `||` or redirect.
  return m ? first.slice(m.index + m[1]!.length).split(/\s*(?:\|\|?|;|&&|\d?>)/)[0]!.trim() : undefined
}

// A call reports its last command's status, so `npm test | tail -3`, `npm test; echo $?` and `npm test || true` exit 0 on a failed test.
// True when the check feeds a pipe without pipefail, or a command after it joins by `;`, `||` or a new line; such a run is evidence of nothing.
export const masked = (command: string): boolean => {
  const [first = '', ...more] = lines(command)
  const m = CHECK.exec(first)
  if (!m) return false
  // Quoted text (a `-t "a|b"` filter) removed; the check's own pipeline runs up to the next `;`, `&&` or `||`.
  const rest = first.slice(m.index + m[1]!.length).replace(/'[^']*'|"[^"]*"/g, '')
  const [own = ''] = rest.split(/;|&&|\|\|/)
  return (own.includes('|') && !/\bset\s+-\w*o\s+pipefail\b/.test(first)) || /;|\|\|/.test(rest.slice(own.length)) || more.length > 0
}

// `git push`, `git -C <dir> push`; a quoted "git push" (a grep pattern) is not one.
export const PUSH = /(^|[;&|(\s])git(\.exe)?(\s+-[^\s;&|]+(\s+[^-\s;&|][^\s;&|]*)?)*\s+push\b/

// The push gate's evidence lasts with the conversation: a mod reload, resume or compaction keeps it; /clear starts over.
const EDIT = { plugin: 'proof', key: 'lastEdit' } as const
const CHECKED = { plugin: 'proof', key: 'lastCheck' } as const
let editedThisTurn = false
// Edit/check timestamps at the last emitted line; the same state is not warned about twice.
let spokeAt = ''

export const line = (now: number, edit: number, check: Check | undefined): string | undefined => {
  if (!check) return edit ? '⚠ untested: code changed and no test has run this session' : undefined
  const cmd = check.cmd.length > 48 ? `${check.cmd.slice(0, 47)}…` : check.cmd
  const when = ago(now - check.at)
  if (edit > check.at) return `⚠ untested: code changed after the last test (${cmd} ${check.ok ? 'passed' : 'failed'} ${when})`
  // Alarm-only: a passing test after the last edit is silent.
  return check.ok ? undefined : `✘ test failed: ${cmd} (${when})`
}

// Read beside each prompt the person typed: what done means for the task, and its proof, are said before the work.
export const CONTRACT = `If this message asks for work, not only an answer, open with three lines written for this task:
Done: the outcome the user will see.
Proof: what you will show for it (a command and its output, a log path, a screenshot), run the way the user will run it.
Stop: when you stop; a claim that something cannot be done or go further needs its own proof (the measurement or search that shows the wall).
If the ones already stated for it still hold, write one line instead: Done/Proof/Stop: as above.
These lines are the plan's success criteria; do not restate them as a separate list.
End the work with each Done line next to its proof, or "unproven: <why>".`

export const register: Register = on => {
  // Typed at the prompt or sent from the phone, mid-turn included; never `claude -p` (evals stay unchanged), notifications, peers or slash commands.
  on('prompt.submit', ($, e, next) =>
    (e.origin?.kind === 'composer' || e.origin?.kind === 'bridge') && !e.command && !e.isMeta
      ? next({ ...e, context: [...(e.context ?? []), CONTRACT] })
      : next(e))

  on('turn.start', ($, e, next) => {
    if (!e.agentId) editedThisTurn = false
    return next(e)
  })

  on('tool.call', { tool: ['Edit', 'Write', 'NotebookEdit'] }, async ($, e, next) => {
    const r = await next(e)
    const file = e.tool === 'NotebookEdit' ? e.notebook_path : e.file_path
    if (r.deny === undefined && !r.isError && CODE.test(file) && !SCRATCH.test(file)) {
      await $.state.set(EDIT, await $.clock.now(), { lasts: 'transcript' })
      editedThisTurn = true
    }
    return r
  })

  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    // Pushing to find out whether CI passes is trial and error: a push waits for the same evidence the line asks for.
    // The person's own `!` commands do not reach tool hooks, so they can still push.
    if (PUSH.test(e.command)) {
      const why = line(await $.clock.now(), (await $.state.get(EDIT)).value ?? 0, (await $.state.get(CHECKED)).value)
      if (why) return { deny: `proof: ${why}. Run the project's check on its own, in the foreground, not piped or followed by another command, then push; if no check applies, tell the user why in one line and give them the push to run.` }
    }
    return next(e)
  })

  // tool.run fires only for a call that was allowed, so a check a settings hook or the person refused is not a failed check.
  on('tool.run', { tool: 'Bash' }, async ($, e, next) => {
    const r = await next(e)
    const cmd = checkOf(e.command)
    // A background run returns at once, before the test has a result, so it proves nothing yet.
    if (r.deny === undefined && cmd && !e.run_in_background && !masked(e.command))
      await $.state.set(CHECKED, { cmd, ok: !r.isError, at: await $.clock.now() }, { lasts: 'transcript' })
    return r
  })

  on('turn.complete', async ($, e, next) => {
    const r = await next(e)
    if (e.agentId || e.reason !== 'answer') return r
    const now = await $.clock.now()
    const lastEdit = (await $.state.get(EDIT)).value ?? 0
    const lastCheck = (await $.state.get(CHECKED)).value
    // Speak only on turns that changed code or ran a test.
    const ranCheck = lastCheck !== undefined && lastCheck.at >= now - e.durationMs
    if (!editedThisTurn && !ranCheck) return r
    const text = line(now, lastEdit, lastCheck)
    const state = `${lastEdit}|${lastCheck?.at}`
    if (!text || state === spokeAt) return r
    spokeAt = state
    return { ...r, text }
  })
}
