import type { Register } from 'claude-code'

// Cheap prefilter: only prompts that look like a correction reach the model call.
export const CORRECTION =
  /^\s*(no|nope|wrong)\b|\b(don'?t|do not|stop|again|wrong|never|i told you|i said|not what i|that'?s not|why did you)\b|תפסיק|שוב|אמרתי|לא נכון|אל תעשה/i

// A prompt that opens with the Orca app's own rules, or mail from another agent there: not the owner speaking.
export const NOT_OWNER = /^(\[Orca|\[Your [A-Z]+\.md |──── From: )/

export const THRESHOLD = 3
export const NONE = 'none'

// examples: the last KEEP corrections per heading, one line each, so a proposal can name the pattern.
export type Store = { counts: Record<string, number>; examples?: Record<string, string[]> }

const KEEP = 5
const excerpt = (text: string): string => text.replace(/\s+/g, ' ').trim().slice(0, 120)

export const headingsOf = (md: string): string[] =>
  [...md.matchAll(/^## +(.+?)\s*$/gm)].map(m => m[1]!)

// Returns the new store and whether this bump just reached the threshold.
export const bump = (s: Store, heading: string, text = ''): { store: Store; hit: boolean } => {
  const n = (s.counts[heading] ?? 0) + 1
  const kept = [...(s.examples?.[heading] ?? []), excerpt(text)].filter(Boolean).slice(-KEEP)
  return { store: { counts: { ...s.counts, [heading]: n }, examples: { ...s.examples, [heading]: kept } }, hit: n === THRESHOLD }
}

export const list = (s: Store): string => {
  const rows = Object.entries(s.counts).sort((a, b) => b[1] - a[1])
  if (!rows.length) return 'Ratchet: no corrections counted yet.'
  return [
    'Ratchet counts (a heading at 3 should become a hook):',
    ...rows.flatMap(([h, n]) => [`  ${n >= THRESHOLD ? '!' : ' '} ${n}  ${h}`, ...(s.examples?.[h] ?? []).map(x => `    "${x}"`)]),
  ].join('\n')
}

export const notice = (heading: string, examples: string[] = []): string =>
  `Ratchet: "${heading}" has now been corrected ${THRESHOLD} times${examples.length ? ` (counted: ${examples.map(x => `"${x}"`).join('; ')})` : ''}. Per the Ratchet rule, propose the strongest layer that fits (a type, a lint or CI check, a test, a hook) instead of another reminder.`

type Env = { env: { get: (n: 'USERPROFILE' | 'HOME') => Promise<string | undefined> } }
type Fs = Env & {
  fs: {
    read: (p: string) => Promise<string>
    stat: (p: string) => Promise<{ version?: number }>
    write: { (p: string, data: string): Promise<void>; (p: string, data: string, o: { ifVersion: number }): Promise<{ isSet: boolean }> }
  }
}

async function home($: Env): Promise<string> {
  return ((await $.env.get('USERPROFILE')) ?? (await $.env.get('HOME')) ?? '').replace(/\\/g, '/')
}

// Outside every git repo, under the user's home.
async function storePath($: Env): Promise<string> {
  return `${await home($)}/.claude-mods-data/ratchet.json`
}

async function load($: Fs): Promise<Store> {
  try {
    const j = JSON.parse(await $.fs.read(await storePath($)))
    return j && typeof j.counts === 'object' ? { counts: j.counts, examples: j.examples ?? {} } : { counts: {} }
  } catch {
    return { counts: {} }
  }
}

// Two sessions can count at once: write only while the file is still the one read (0 = absent), else re-read.
export async function count($: Fs, heading: string, text: string): Promise<ReturnType<typeof bump> | undefined> {
  const p = await storePath($)
  for (let i = 0; i < 5; i++) {
    const version = await $.fs.stat(p).then(s => s.version, () => 0)
    const r = bump(await load($), heading, text)
    const data = JSON.stringify(r.store, null, 2)
    // No version (a hook answered stat without one): nothing to condition on, so a plain write.
    if (version === undefined) {
      await $.fs.write(p, data)
      return r
    }
    if ((await $.fs.write(p, data, { ifVersion: version })).isSet) return r
  }
  return undefined
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await $.command.register({ name: 'ratchet', description: 'Show how often each CLAUDE.md rule was corrected' })
    return next(e)
  })

  on('command.run', { command: 'ratchet' }, async $ => ({ text: list(await load($)) }))

  on('prompt.submit', async ($, e, next) => {
    // Skip slash commands, meta prompts, Orca's own text and anything that does not look like a correction.
    if (!e.command && !e.isMeta && !NOT_OWNER.test(e.text) && CORRECTION.test(e.text)) {
      void (async () => {
        try {
          const md = await $.fs.read(`${await home($)}/.claude/CLAUDE.md`)
          const headings = headingsOf(md)
          if (headings.length < 1) return
          const label = await $.model.classify(
            `A user corrected an AI coding assistant. Which rule section of its instructions does the correction belong to, or none if it is not a correction?\n\n${e.text.slice(0, 500)}`,
            [...headings, NONE],
          )
          if (label === undefined || label === NONE) return
          const counted = await count($, label, e.text)
          if (!counted) return
          const { store, hit } = counted
          if (hit) {
            $.ui.log(notice(label, store.examples?.[label]))
            $.ui.toast(notice(label), { timeoutMs: 10000 })
          }
        } catch {
          // best effort: a failed classification must never disturb the prompt
        }
      })()
    }
    return next(e)
  })
}
