#!/usr/bin/env node
// Did you edit a third-party skill since `skills add` installed it? install-skills.sh --update asks this when it has
// no checksum record of the install (anything installed before cc-jig kept one). The skills CLI records the folder it
// installed in its lock file (skillFolderHash): a GitHub tree, listed here with one API call, or, when the CLI could
// not reach the API, its own sha256 of the files (hashSkillFiles in skills 1.8.1, mirrored below).
// Usage: node skill-edited.mjs <skill dir> <name> [a line cc-jig adds to SKILL.md, ignored when comparing]
// Prints one line: same | edited <file> | unknown <why> (could not check now) | none <why> (nothing to check against)
// No process.exit: on Windows it aborts while fetch is closing its socket, and on macOS it can cut off the output.
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

const [dir, name, patchLine] = process.argv.slice(2);
// the CLI leaves these out of an install and of its hash
const excluded = (n, isDir) => (isDir ? ['.git', '__pycache__', '__pypackages__'].includes(n) : n === 'metadata.json');
const lf = (b) => (b.includes(0) || !b.includes('\r\n') ? b : Buffer.from(b.toString('latin1').replaceAll('\r\n', '\n'), 'latin1'));
// the line as install-skills.sh's awk inserts it: after a newline, ended by \n
const unpatch = (p, b) => (patchLine && p === 'SKILL.md' ? Buffer.from(b.toString('latin1').replace(`\n${patchLine}\n`, '\n'), 'latin1') : b);

async function verdict() {
  const state = process.env.XDG_STATE_HOME;
  let lock;
  try {
    lock = JSON.parse(readFileSync(state ? join(state, 'skills', '.skill-lock.json') : join(homedir(), '.agents', '.skill-lock.json'), 'utf8'));
  } catch { return 'none no lock file'; }
  if (!(lock.version >= 3)) return 'none the lock file is from an older skills CLI';
  const entry = lock.skills?.[name];
  if (!entry) return 'none not in the lock file';
  const hash = entry.skillFolderHash || '';

  const files = [];
  (function walk(d, pre) {
    for (const n of readdirSync(d)) {
      const p = join(d, n), isDir = statSync(p).isDirectory();
      if (excluded(n, isDir)) continue;
      if (isDir) walk(p, `${pre}${n}/`); else files.push([`${pre}${n}`, readFileSync(p)]);
    }
  })(dir, '');

  if (/^[0-9a-f]{40}$/.test(hash)) {
    if (entry.sourceType !== 'github' || !/^[\w.-]+\/[\w.-]+$/.test(entry.source || '')) return 'none not installed from GitHub';
    const api = process.env.GITHUB_API_URL || 'https://api.github.com';
    // without a token GitHub allows 60 requests an hour, shared with the skills CLI. gh's login token goes to github.com only
    let token = process.env.GITHUB_TOKEN || process.env.GH_TOKEN;
    if (!token && api === 'https://api.github.com') {
      try { token = execFileSync('gh', ['auth', 'token', '--hostname', 'github.com'], { encoding: 'utf8', timeout: 5000, stdio: ['ignore', 'pipe', 'ignore'] }).trim(); } catch {}
    }
    const get = (auth) => fetch(`${api}/repos/${entry.source}/git/trees/${hash}?recursive=1`, {
      headers: { Accept: 'application/vnd.github+json', 'User-Agent': 'cc-jig', ...(auth && { Authorization: `Bearer ${auth}` }) },
      signal: AbortSignal.timeout(15000),
    });
    let tree;
    try {
      let r = await get(token);
      // an expired token gets 401 even for a public repo, which needs none
      if (r.status === 401 && token) { await r.body?.cancel(); token = ''; r = await get(''); }
      // 404/422: that folder is gone from the repo for good, so there is nothing to compare with
      if (r.status === 404 || r.status === 422) return `none GitHub no longer has the installed version (${r.status})`;
      if ((r.status === 403 || r.status === 429) && r.headers.get('x-ratelimit-remaining') === '0') {
        const reset = Number(r.headers.get('x-ratelimit-reset'));
        const until = reset > 0 ? ` until ${new Date(reset * 1000).toTimeString().slice(0, 5)}` : '';
        return token ? `unknown GitHub's hourly request limit is used up${until}`
          : `unknown GitHub's hourly limit for requests without a token is used up${until}; gh auth login raises it`;
      }
      if (!r.ok) return `unknown GitHub answered ${r.status}`;
      tree = await r.json();
    } catch (e) { return `unknown ${e.name === 'TimeoutError' ? 'GitHub did not answer' : 'GitHub could not be reached'}`; }
    if (tree.truncated || !Array.isArray(tree.tree)) return 'unknown GitHub listed only part of the folder';
    const want = new Map(tree.tree.filter((e) => e.type === 'blob' && !e.path.split('/').some((n, i, a) => excluded(n, i < a.length - 1))).map((e) => [e.path, e.sha]));
    const blob = (b) => createHash('sha1').update(`blob ${b.length}\0`).update(b).digest('hex');
    for (const [p, b] of files) {
      const u = unpatch(p, b);
      if (![b, lf(b), u, lf(u)].some((v) => blob(v) === want.get(p))) return `edited ${p}`;
      want.delete(p);
    }
    return want.size ? `edited ${want.keys().next().value} (deleted)` : 'same';
  }
  if (/^[0-9a-f]{64}$/.test(hash)) {
    const sum = (un) => {
      const h = createHash('sha256');
      const entries = files.map(([p, b]) => [Buffer.from(p, 'utf8'), lf(un ? unpatch(p, b) : b)]).sort((x, y) => Buffer.compare(x[0], y[0]));
      for (const [p, b] of entries) h.update(p).update('\0').update(String(b.length)).update('\0').update(b);
      return h.digest('hex');
    };
    return sum(false) === hash || (patchLine && sum(true) === hash) ? 'same' : 'edited (its files differ from the install)';
  }
  return 'none no folder hash in the lock file';
}

console.log(await verdict());
