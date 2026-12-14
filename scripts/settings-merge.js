#!/usr/bin/env node
// Three-way merge of settings.json by key path, so an update keeps what you and Claude Code wrote
// (/permissions, /model and /plugin all write this file) and still brings in what cc-jig changed.
// Usage: node settings-merge.js <base|-> <yours> <cc-jig> <out>
//   git merge driver (.gitattributes, set up by bootstrap.sh and update.sh): %O %B %A %A, since in a
//     rebase and in an autostash apply %B is your side and %A is upstream's
//   bootstrap.sh carry-over: base "-" (none), yours = the settings.json you had before installing
// Objects merge per key; arrays merge as sets (an item one side added is added, an item one side
// removed is removed). A value both sides changed differently keeps yours and prints its key path (never
// the values: settings.json holds tokens), also appended to $CC_JIG_MERGE_LOG when set. Which side is
// yours is known in the carry-over, in update.sh (it sets CC_JIG_MERGE_LOG) and in a rebase. In a git merge,
// cherry-pick or stash pop it is not (%A is yours in a merge): there such a value stays as checked out (%A)
// and the exit is 1, so git marks the file as conflicted. Exit 2 on unreadable or invalid input.
'use strict';
const fs = require('fs');

const MISSING = Symbol('missing');
const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const has = (o, k) => isObj(o) && Object.prototype.hasOwnProperty.call(o, k);

function equal(a, b) {
  if (a === b) return true;
  if (Array.isArray(a) && Array.isArray(b)) return a.length === b.length && a.every((x, i) => equal(x, b[i]));
  if (isObj(a) && isObj(b)) {
    const ka = Object.keys(a);
    return ka.length === Object.keys(b).length && ka.every((k) => has(b, k) && equal(a[k], b[k]));
  }
  return false;
}

// canonical form for set membership: key order does not matter
const canon = (v) => JSON.stringify(v, (k, x) => (isObj(x) ? Object.fromEntries(Object.keys(x).sort().map((y) => [y, x[y]])) : x));

function mergeArrays(base, yours, cc) {
  const b = new Set(base.map(canon)), y = new Set(yours.map(canon)), c = new Set(cc.map(canon));
  // Both sides replaced the same item with different new ones (an edited hook): a union would run both
  const goneBoth = [...b].some((x) => !y.has(x) && !c.has(x));
  const newYours = yours.filter((x) => !b.has(canon(x)) && !c.has(canon(x)));
  const newCc = cc.filter((x) => !b.has(canon(x)) && !y.has(canon(x)));
  if (goneBoth && newYours.length && newCc.length && [...yours, ...cc].some((x) => x !== null && typeof x === 'object')) return MISSING;
  // cc-jig's order, minus what you removed, then what only you added
  return [...cc.filter((x) => !b.has(canon(x)) || y.has(canon(x))), ...newYours];
}

function merge(base, yours, cc, path, conflicts) {
  if (equal(yours, cc)) return yours;
  if (equal(yours, base)) return cc;
  if (equal(cc, base)) return yours;
  if (isObj(yours) && isObj(cc)) {
    const out = Object.create(null);
    for (const k of [...Object.keys(cc), ...Object.keys(yours).filter((k) => !has(cc, k))]) {
      const v = merge(has(base, k) ? base[k] : MISSING, has(yours, k) ? yours[k] : MISSING, has(cc, k) ? cc[k] : MISSING,
        path ? `${path}.${k}` : k, conflicts);
      if (v !== MISSING) out[k] = v;
    }
    return out;
  }
  if (Array.isArray(yours) && Array.isArray(cc) && (base === MISSING || Array.isArray(base))) {
    const v = mergeArrays(base === MISSING ? [] : base, yours, cc);
    if (v !== MISSING) return v;
  }
  conflicts.push(path || '(whole file)');
  return yours;
}

function read(file) {
  if (file === '-') return {};
  const text = fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, '');
  // git hands the driver an empty base when the file has no common ancestor
  if (!text.trim()) return {};
  const v = JSON.parse(text);
  if (!isObj(v)) throw new Error('not a JSON object');
  return v;
}

// a rebase replays your commits onto upstream: %B is yours, also while its autostash is applied
function inRebase() {
  try {
    const gp = (p) => require('child_process').execFileSync('git', ['rev-parse', '--git-path', p], { stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim();
    return fs.existsSync(gp('rebase-merge')) || fs.existsSync(gp('rebase-apply'));
  } catch (e) {
    return false;
  }
}

function main(argv) {
  if (argv.length !== 4) {
    console.error('usage: settings-merge.js <base|-> <yours> <cc-jig> <out>');
    return 2;
  }
  const docs = [];
  for (const f of argv.slice(0, 3)) {
    try { docs.push(read(f)); } catch (e) { console.error(`settings-merge: ${f}: ${e.message}`); return 2; }
  }
  const conflicts = [];
  const known = argv[0] === '-' || !!process.env.CC_JIG_MERGE_LOG || inRebase();
  // side unknown: merge with %A (argv[2]) as "yours", so a value both changed stays as checked out
  const result = known ? merge(docs[0], docs[1], docs[2], '', conflicts) : merge(docs[0], docs[2], docs[1], '', conflicts);
  fs.writeFileSync(argv[3], JSON.stringify(result, null, 2) + '\n');
  const lines = conflicts.map((c) => known ? `settings.json ${c}: you and cc-jig both changed it; kept yours`
    : `settings.json ${c}: both sides changed it; left as checked out, the file is marked as conflicted`);
  for (const l of lines) console.log(l);
  if (lines.length && process.env.CC_JIG_MERGE_LOG) fs.appendFileSync(process.env.CC_JIG_MERGE_LOG, lines.map((l) => l + '\n').join(''));
  return known || !conflicts.length ? 0 : 1;
}

process.exitCode = main(process.argv.slice(2));
