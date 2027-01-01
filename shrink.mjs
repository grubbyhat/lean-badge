// Shortens the C that Lean wrote, for the store's limit of 1 MB of source: unused
// declarations go, and the longest repeated names get short ones, each a #define
// in lean.h, so the compiler still sees the same program. node shrink.mjs <app folder>
import fs from 'node:fs';
const dir = process.argv[2], h = dir + '/lean/lean.h';
const files = fs.readdirSync(dir).filter((f) => f.endsWith('_lean.c')).map((f) => dir + '/' + f);
const token = /"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[A-Za-z_][A-Za-z0-9_]*/g;
const count = new Map(), texts = new Map();
for (const f of files) {
  let s = fs.readFileSync(f, 'utf8');
  const seen = new Map();
  for (const [t] of s.matchAll(token)) seen.set(t, (seen.get(t) ?? 0) + 1);
  s = s.split('\n').filter((l) => {
    const m = l.match(/^(?:extern )?(?:LO|lean_object\*|u?int\d+_t|size_t|double) ([A-Za-z_][A-Za-z0-9_]*)\([^(){}]*\);$/);
    return !(m && seen.get(m[1]) === 1);
  }).join('\n');
  // Generated local variables have long, descriptive names. Give each
  // distinct name a unique short spelling, leaving string literals intact.
  const locals = new Map();
  if (/\bY[0-9a-z]+\b/.test(s)) throw Error('local spelling collision');
  s = s.split('\n').map(l => l.startsWith('#') ? l :
    l.replace(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[A-Za-z_][A-Za-z0-9_]*| +/g,
      (t, i) => {
        if (t[0] === ' ') return i && /[,;{}()=]/.test(l[i-1]) || l[i+t.length] === '=' || i+t.length === l.length ? '' : t;
        if (!/^v_\w*_\d+_$/.test(t)) return t;
        if (!locals.has(t)) locals.set(t, 'Y'+locals.size.toString(36));
        return locals.get(t);
      })).join('\n');
  texts.set(f, s);
}
const header = fs.readFileSync(h, 'utf8');
const taken = new Set(header.match(/[A-Za-z_][A-Za-z0-9_]*/g));
for (const s of texts.values()) for (const [t] of s.matchAll(token)) { count.set(t, (count.get(t) ?? 0) + 1); taken.add(t); }
const names = [...count].filter(([t]) => /^(lean_|l_|LEAN_|lp_|initialize_)/.test(t) && !/^lean_badge_/.test(t)).sort((a, b) => b[1] * b[0].length - a[1] * a[0].length);
const short = new Map(); let n = 0, defs = '';
for (const [t, k] of names) {
  let z; do z = 'Z' + (n++).toString(36); while (taken.has(z));
  if (k * (t.length - z.length) <= 10 + z.length + t.length) { n--; continue; }
  short.set(t, z); defs += `#define ${z} ${t}\n`;
}
for (const [f, s] of texts) fs.writeFileSync(f, s.split('\n').map((l) => l.startsWith('#') ? l : l.replace(token, (t) => short.get(t) ?? t)).join('\n'));
fs.writeFileSync(h, header + defs);
console.log(`shrink: ${short.size} names`);
