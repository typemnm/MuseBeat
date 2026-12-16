#!/usr/bin/env node
/*
 * PRISMA BEAT single-file build (no dependencies)
 *   node build.js  →  dist/prisma-beat.html
 *
 * Inlines every <link rel="stylesheet" href> and <script src> referenced by index.html,
 * in document order. Fails (exit 1) if any referenced file is missing.
 */
'use strict';
const fs = require('fs');
const path = require('path');

const ROOT = __dirname;
const SRC = path.join(ROOT, 'index.html');
const OUT_DIR = path.join(ROOT, 'dist');
const OUT = path.join(OUT_DIR, 'prisma-beat.html');

function fail(msg) {
  console.error('\n[build] 실패: ' + msg + '\n');
  process.exit(1);
}

if (!fs.existsSync(SRC)) fail('index.html 을 찾을 수 없습니다: ' + SRC);
let html = fs.readFileSync(SRC, 'utf8');

const LINK_RE = /<link\b[^>]*\brel=["']?stylesheet["']?[^>]*>/gi;
const SCRIPT_RE = /<script\b([^>]*)\bsrc=["']([^"']+)["']([^>]*)>\s*<\/script\s*>/gi;
const HREF_RE = /\bhref=["']([^"']+)["']/i;

// ---------- collect & verify every referenced file first ----------
const refs = [];
html.replace(LINK_RE, (tag) => { const m = tag.match(HREF_RE); if (m) refs.push(m[1]); return tag; });
html.replace(SCRIPT_RE, (tag, a, src) => { refs.push(src); return tag; });

const isRemote = (u) => /^(https?:)?\/\//i.test(u) || /^data:/i.test(u);
const remote = refs.filter(isRemote);
if (remote.length) fail('외부 리소스는 인라인할 수 없습니다: ' + remote.join(', '));
const missing = refs.filter((r) => !fs.existsSync(path.join(ROOT, r.split(/[?#]/)[0])));
if (missing.length) fail('참조된 파일이 없습니다:\n  - ' + missing.join('\n  - '));

function read(rel) { return fs.readFileSync(path.join(ROOT, rel.split(/[?#]/)[0]), 'utf8'); }

// ---------- escaping ----------
// Inside <script>, the HTML tokenizer only cares about "</script" (ends the element) and "<!--"
// (can enter the double-escaped state together with "<script"). Rewrite both so the JS meaning is kept:
//   "</script" → "<\/script"  (valid in strings, regexes incl. /u, template literals and comments)
//   "<!--"     → "<\x21--"    (\x21 is "!" in strings, regexes and templates)
function escapeScript(js) {
  return js
    .replace(/<\/(script)/gi, (m, w) => '<\\/' + w)
    .replace(/<!--/g, () => '<\\x21--');
}
function escapeStyle(css) {
  return css.replace(/<\/(style)/gi, (m, w) => '<\\/' + w);
}

// ---------- inline (function replacers: no "$&"-style surprises from file contents) ----------
let nCss = 0, nJs = 0;
html = html.replace(LINK_RE, (tag) => {
  const m = tag.match(HREF_RE);
  if (!m) return tag;
  nCss++;
  return '<style data-file="' + m[1] + '">\n' + escapeStyle(read(m[1])) + '\n</style>';
});
html = html.replace(SCRIPT_RE, (tag, a, src) => {
  nJs++;
  return '<script data-file="' + src + '">\n' + escapeScript(read(src)) + '\n</script>';
});

// sanity: every reference found during verification was inlined
if (nCss + nJs !== refs.length) fail(`참조 ${refs.length}개 중 ${nCss + nJs}개만 인라인되었습니다`);

fs.mkdirSync(OUT_DIR, { recursive: true });
fs.writeFileSync(OUT, html);
const kb = (fs.statSync(OUT).size / 1024).toFixed(1);
console.log(`[build] CSS ${nCss}개, JS ${nJs}개 인라인 → ${path.relative(ROOT, OUT)} (${kb} KB)`);
