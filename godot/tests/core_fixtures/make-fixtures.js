'use strict';
/*
 * PRISMA BEAT — Godot 포트 CORE 테스트용 웹 기준 데이터 생성기 (Node, 의존성 없음)
 *
 *   node godot/tests/core_fixtures/make-fixtures.js     (저장소 어디서 실행해도 됨)
 *
 * 웹 구현(js/core.js, js/chartgen-core.js)을 그대로 불러
 *   web_export.pbchart.json  웹 makeChartExport로 만든 채보 파일(합성 음원 12초를 웹 채보 생성기로 분석)
 *   web_cases.json           입력 → 웹 함수 결과 쌍(parseChartFile, calibrateOffset, formatBpm, isValidBpm,
 *                            parseFileName, chartFileName, makeChartExport)
 * 를 쓴다. godot/tests/core_web_parity_test.gd가 같은 입력을 Godot 함수에 넣어 결과를 비교한다.
 * JSON에 담을 수 없는 수(NaN, ±Infinity)는 {"$num":"NaN"} 형태로, undefined는 {"$undef":true}로 적는다.
 */
var fs = require('fs');
var path = require('path');
var vm = require('vm');

var ROOT = path.join(__dirname, '..', '..', '..');
var ctx = { console: console };
ctx.window = ctx;
vm.createContext(ctx);
vm.runInContext(fs.readFileSync(path.join(ROOT, 'js', 'core.js'), 'utf8'), ctx);
var C = ctx.PB.Core;
var core = require(path.join(ROOT, 'js', 'chartgen-core.js'));
var S = require(path.join(ROOT, 'test', 'chartgen-synth.js'));

function enc(v) {
  if (typeof v === 'number' && !isFinite(v)) return { $num: String(v) };
  if (v === undefined) return { $undef: true };
  if (Array.isArray(v)) return v.map(enc);
  if (v && typeof v === 'object') { var o = {}; Object.keys(v).forEach(function (k) { o[k] = enc(v[k]); }); return o; }
  return v;
}
// results come from another vm context: normalise through JSON-ish copy keeping special numbers
function plain(v) { return enc(v); }

// ---- web export of a real (synthetic) analysis ----
var SR = 22050;
var track = S.trackB(SR, 12, 3);
var analysis = core.analyze(track.x, SR, {});
var meta = { title: '합성 트랙 B', artist: 'Synth Unit', duration: analysis.duration, bpmOverride: null, offsetMs: 12 };
var exported = C.makeChartExport(meta, analysis);
var exportText = JSON.stringify(exported);
fs.writeFileSync(path.join(__dirname, 'web_export.pbchart.json'), exportText);

// ---- parseChartFile cases ----
function clone(o) { return JSON.parse(JSON.stringify(o)); }
var base = clone(exported);
['normal', 'hard', 'expert'].forEach(function (d) { base.analysis.charts[d].notes = base.analysis.charts[d].notes.slice(0, 4); });
base.analysis.charts.easy.notes = [
  { t: 2, lane: 0, type: 'tap' },
  { t: 2.5, lane: 5, type: 'flick' },
  { t: 3, lane: 2, type: 'hold', dur: 0.8 }
];
var D = base.analysis.duration;
function mut(fn) { var o = clone(base); fn(o); return JSON.stringify(o); }
function rawMut(fn) { return fn(JSON.stringify(base)); }
// sets a field to a sentinel number, then swaps the sentinel for a literal JSON cannot express as a finite double
var SENT = 7777777.125;
function bigMut(lit, fn) { var t = mut(fn); if (t.indexOf(String(SENT)) < 0) throw new Error('sentinel'); return t.replace(String(SENT), lit); }
var chartCases = [];
function pc(label, text, dur) { chartCases.push({ label: label, text: text, songDuration: dur === undefined ? D : dur }); }

pc('web export as-is', exportText);
pc('base', JSON.stringify(base));
pc('song duration 0 → file duration', JSON.stringify(base), 0);
pc('song duration negative', JSON.stringify(base), -3);
pc('song duration NaN', JSON.stringify(base), NaN);
pc('song duration Infinity', JSON.stringify(base), Infinity);
pc('song shorter than notes', JSON.stringify(base), 1.5);
pc('song longer', JSON.stringify(base), D + 30);
pc('empty text', '');
pc('bad JSON', '{"format": "prisma-beat-chart", ');
pc('null', 'null');
pc('array', '[]');
pc('number', '123');
pc('string', '"prisma-beat-chart"');
pc('trailing comma', rawMut(function (s) { return s.replace(/\}$/, ',}'); }));
pc('trailing comma in notes', rawMut(function (s) { return s.replace('"dur":0.8}]', '"dur":0.8},]'); }));
pc('trailing comma in object', rawMut(function (s) { return s.replace('"dur":0.8}]', '"dur":0.8,}]'); }));
pc('leading zero number', rawMut(function (s) { return s.replace('"t":2,', '"t":02,'); }));
pc('trailing dot number', rawMut(function (s) { return s.replace('"t":2,', '"t":2.,'); }));
pc('dot-leading number', rawMut(function (s) { return s.replace('"t":2.5,', '"t":-.5,'); }));
pc('raw tab inside string', rawMut(function (s) { return s.replace('"title":"', '"title":"a\tb'); }));
pc('raw control char inside string', rawMut(function (s) { return s.replace('"title":"', '"title":"\u0001'); }));
pc('form feed whitespace', '\f' + JSON.stringify(base));
pc('vertical tab whitespace', JSON.stringify(base) + '\u000b');
pc('nbsp whitespace', '\u00a0' + JSON.stringify(base));
pc('BOM prefix (web parse itself rejects)', '\ufeff' + JSON.stringify(base));
pc('comment', '// x\n' + JSON.stringify(base));
pc('NaN literal', rawMut(function (s) { return s.replace('"t":2,', '"t":NaN,'); }));
pc('Infinity literal', rawMut(function (s) { return s.replace('"t":2,', '"t":Infinity,'); }));
pc('single quotes', "{'format':'prisma-beat-chart'}");
pc('escaped slash and unicode escapes ok', rawMut(function (s) { return s.replace('"title":"', '"title":"\\/\\u0041\\n'); }));
pc('bad escape', rawMut(function (s) { return s.replace('"title":"', '"title":"\\x41'); }));
pc('whitespace everywhere ok', ' \n\t\r' + JSON.stringify(base, null, 2) + ' \r\n');
pc('duplicate keys (last wins)', rawMut(function (s) { return s.replace('{"format":"prisma-beat-chart"', '{"format":"other","format":"prisma-beat-chart"'); }));
pc('duplicate keys (last wins, bad)', rawMut(function (s) { return s.replace('{"format":"prisma-beat-chart"', '{"format":"prisma-beat-chart","format":"x"'); }));
pc('exponent numbers ok', rawMut(function (s) { return s.replace('"t":2,', '"t":2.0E+0,').replace('"t":3,', '"t":30e-1,'); }));
pc('exponent leading zero ok', rawMut(function (s) { return s.replace('"t":2,', '"t":2e00,'); }));
pc('negative zero t ok', rawMut(function (s) { return s.replace('"t":2,', '"t":-0,'); }));
pc('missing format', mut(function (o) { delete o.format; }));
pc('wrong format', mut(function (o) { o.format = 'other-game-chart'; }));
pc('format case', mut(function (o) { o.format = 'Prisma-Beat-Chart'; }));
pc('format number', mut(function (o) { o.format = 1; }));
pc('version 2', mut(function (o) { o.version = 2; }));
pc('version "1"', mut(function (o) { o.version = '1'; }));
pc('version 1.0 text', rawMut(function (s) { return s.replace('"version":1', '"version":1.0'); }));
pc('version 1.5', mut(function (o) { o.version = 1.5; }));
pc('version true', mut(function (o) { o.version = true; }));
pc('version missing', mut(function (o) { delete o.version; }));
pc('analysis missing', mut(function (o) { delete o.analysis; }));
pc('analysis array', mut(function (o) { o.analysis = []; }));
pc('analysis string', mut(function (o) { o.analysis = 'x'; }));
pc('analysis null', mut(function (o) { o.analysis = null; }));
['bpm', 'offset', 'duration', 'previewStart'].forEach(function (k) {
  pc(k + ' missing', mut(function (o) { delete o.analysis[k]; }));
  pc(k + ' string', mut(function (o) { o.analysis[k] = '120'; }));
  pc(k + ' null', mut(function (o) { o.analysis[k] = null; }));
  pc(k + ' bool', mut(function (o) { o.analysis[k] = true; }));
  pc(k + ' array', mut(function (o) { o.analysis[k] = [1]; }));
  pc(k + ' 1e400', bigMut('1e400', function (o) { o.analysis[k] = SENT; }));
  pc(k + ' -1e400', bigMut('-1e400', function (o) { o.analysis[k] = SENT; }));
});
pc('bpm 0', mut(function (o) { o.analysis.bpm = 0; }));
pc('bpm negative', mut(function (o) { o.analysis.bpm = -120; }));
pc('bpm 1000 ok', mut(function (o) { o.analysis.bpm = 1000; }));
pc('bpm 1000.5', mut(function (o) { o.analysis.bpm = 1000.5; }));
pc('bpm tiny ok', mut(function (o) { o.analysis.bpm = 1e-9; }));
pc('duration 0', mut(function (o) { o.analysis.duration = 0; }));
pc('duration negative', mut(function (o) { o.analysis.duration = -1; }));
pc('duration 0 with song duration', mut(function (o) { o.analysis.duration = 0; }), 50);
pc('offset negative ok', mut(function (o) { o.analysis.offset = -0.25; }));
pc('previewStart negative clamps', mut(function (o) { o.analysis.previewStart = -5; }));
pc('previewStart past end clamps', mut(function (o) { o.analysis.previewStart = 9999; }));
pc('previewStart past song end clamps (song shorter)', mut(function (o) { o.analysis.previewStart = D - 1; }), D - 3);
pc('bpmAuto kept', mut(function (o) { o.analysis.bpmAuto = 128.5; }));
pc('bpmAuto 0 dropped', mut(function (o) { o.analysis.bpmAuto = 0; }));
pc('bpmAuto negative dropped', mut(function (o) { o.analysis.bpmAuto = -3; }));
pc('bpmAuto string dropped', mut(function (o) { o.analysis.bpmAuto = '128'; }));
pc('bpmAuto null dropped', mut(function (o) { o.analysis.bpmAuto = null; }));
pc('bpmAuto 1e400 dropped', bigMut('1e400', function (o) { o.analysis.bpmAuto = SENT; }));
pc('top-level duration 1e400 ignored', bigMut('1e400', function (o) { o.duration = SENT; }));
pc('bpmAuto huge kept', mut(function (o) { o.analysis.bpmAuto = 99999; }));
pc('unknown keys dropped', mut(function (o) {
  o.analysis.junk = { evil: true }; o.junk = [1, 2]; o.analysis.charts.easy.junk = 'x';
  o.analysis.charts.easy.notes[0].evil = '<b>x</b>'; o.analysis.charts.junk = { notes: 5 };
}));
pc('nested junk depth 200', rawMut(function (s) { return s.replace('{"format"', '{"junk":' + '['.repeat(200) + ']'.repeat(200) + ',"format"'); }));
pc('charts missing', mut(function (o) { delete o.analysis.charts; }));
pc('charts array', mut(function (o) { o.analysis.charts = []; }));
pc('charts null', mut(function (o) { o.analysis.charts = null; }));
['easy', 'normal', 'hard', 'expert'].forEach(function (d) {
  pc(d + ' missing', mut(function (o) { delete o.analysis.charts[d]; }));
  pc(d + ' array', mut(function (o) { o.analysis.charts[d] = []; }));
  pc(d + ' string', mut(function (o) { o.analysis.charts[d] = 'x'; }));
});
pc('level missing', mut(function (o) { delete o.analysis.charts.hard.level; }));
pc('level string', mut(function (o) { o.analysis.charts.hard.level = '7'; }));
pc('level -1', mut(function (o) { o.analysis.charts.hard.level = -1; }));
pc('level 0 ok', mut(function (o) { o.analysis.charts.hard.level = 0; }));
pc('level 100 ok', mut(function (o) { o.analysis.charts.hard.level = 100; }));
pc('level 100.5', mut(function (o) { o.analysis.charts.hard.level = 100.5; }));
pc('level fractional ok', mut(function (o) { o.analysis.charts.hard.level = 7.25; }));
pc('level 1e400', bigMut('1e400', function (o) { o.analysis.charts.hard.level = SENT; }));
pc('notes missing', mut(function (o) { delete o.analysis.charts.normal.notes; }));
pc('notes object', mut(function (o) { o.analysis.charts.normal.notes = { 0: { t: 1, lane: 0, type: 'tap' } }; }));
pc('notes string', mut(function (o) { o.analysis.charts.normal.notes = 'x'; }));
pc('notes empty ok', mut(function (o) { o.analysis.charts.normal.notes = []; }));
pc('chart version/difficulty ignored', mut(function (o) { o.analysis.charts.normal.version = 9; o.analysis.charts.normal.difficulty = 'expert'; }));
function noteMut(label, fn) { pc(label, mut(function (o) { fn(o.analysis.charts.easy.notes); })); }
noteMut('note number', function (n) { n[1] = 5; });
noteMut('note null', function (n) { n[1] = null; });
noteMut('note array', function (n) { n[1] = [2.5, 5, 'flick']; });
noteMut('note string', function (n) { n[1] = 'tap'; });
noteMut('t missing', function (n) { delete n[0].t; });
noteMut('t string', function (n) { n[0].t = '2'; });
noteMut('t null', function (n) { n[0].t = null; });
noteMut('t negative', function (n) { n[0].t = -0.001; });
noteMut('t zero ok', function (n) { n[0].t = 0; });
pc('t 1e400', bigMut('1e400', function (o) { o.analysis.charts.easy.notes[0].t = SENT; }));
pc('t -1e400', bigMut('-1e400', function (o) { o.analysis.charts.easy.notes[0].t = SENT; }));
noteMut('t past song end', function (n) { n[2].t = 999; });
noteMut('t exactly at limit ok', function (n) { n[2].t = D + 1; n[2].type = 'tap'; delete n[2].dur; });
noteMut('t just past limit', function (n) { n[2].t = D + 1.000001; n[2].type = 'tap'; delete n[2].dur; });
noteMut('unsorted', function (n) { n.reverse(); });
noteMut('equal t ok', function (n) { n[1].t = 2; });
noteMut('lane 9', function (n) { n[1].lane = 9; });
noteMut('lane 6', function (n) { n[1].lane = 6; });
noteMut('lane -1', function (n) { n[1].lane = -1; });
noteMut('lane 2.5', function (n) { n[1].lane = 2.5; });
noteMut('lane string', function (n) { n[1].lane = '2'; });
noteMut('lane bool', function (n) { n[1].lane = true; });
noteMut('lane null', function (n) { n[1].lane = null; });
noteMut('lane missing', function (n) { delete n[1].lane; });
pc('lane 2.0 text ok', rawMut(function (s) { return s.replace('"lane":5,', '"lane":5.0,'); }));
pc('lane 5e0 ok', rawMut(function (s) { return s.replace('"lane":5,', '"lane":5e0,'); }));
pc('lane 1e400', bigMut('1e400', function (o) { o.analysis.charts.easy.notes[1].lane = SENT; }));
pc('lane -0 ok', rawMut(function (s) { return s.replace('"lane":0,', '"lane":-0,'); }));
noteMut('type TAP', function (n) { n[0].type = 'TAP'; });
noteMut('type missing', function (n) { delete n[0].type; });
noteMut('type number', function (n) { n[0].type = 1; });
noteMut('type slide', function (n) { n[0].type = 'slide'; });
noteMut('hold without dur', function (n) { delete n[2].dur; });
noteMut('hold dur 0', function (n) { n[2].dur = 0; });
noteMut('hold dur negative', function (n) { n[2].dur = -1; });
noteMut('hold dur string', function (n) { n[2].dur = '1'; });
pc('hold dur 1e400', bigMut('1e400', function (o) { o.analysis.charts.easy.notes[2].dur = SENT; }));
pc('flick dur 1e400 ignored', bigMut('1e400', function (o) { o.analysis.charts.easy.notes[1].dur = SENT; }));
noteMut('hold past end', function (n) { n[2].dur = D; });
noteMut('hold ends exactly at limit ok', function (n) { n[2].t = 1; n[2].dur = D; n.sort(function (a, b) { return a.t - b.t; }); });
noteMut('tap with dur (dropped)', function (n) { n[0].dur = 3; });
noteMut('flick with bad dur (ignored)', function (n) { n[1].dur = 'x'; });
noteMut('hold tiny dur ok', function (n) { n[2].dur = 1e-12; });
noteMut('denormal t ok', function (n) { n[0].t = 5e-324; });
pc('unicode title ok', mut(function (o) { o.title = '한글 제목 \u3000 🎵'; o.artist = '아티스트'; }));
pc('second-difficulty error message', mut(function (o) { o.analysis.charts.expert.notes = [{ t: 1, lane: 0, type: 'tap' }, { t: 2, lane: 0, type: 'bad' }]; }));
pc('error in normal chart 1st note', mut(function (o) { o.analysis.charts.normal.notes = [{ t: -1, lane: 0, type: 'tap' }]; }));

function encResult(r) { return plain(r); }
chartCases.forEach(function (c) { c.expected = encResult(C.parseChartFile(c.text, c.songDuration)); c.songDuration = enc(c.songDuration); });

// generated large cases (Godot rebuilds the same text; only the descriptor is stored)
function genMany(n) {
  var o = clone(base);
  var notes = [];
  for (var i = 0; i < n; i++) notes.push({ t: 2, lane: i % 6, type: 'tap' });
  o.analysis.charts.hard.notes = notes;
  return JSON.stringify(o);
}
var generated = [
  { gen: 'manyNotes', n: 20000 },
  { gen: 'manyNotes', n: 20001 },
  { gen: 'pad', n: 5 * 1024 * 1024 - 10 },
  { gen: 'pad', n: 5 * 1024 * 1024 - 9 }
];
// Godot rebuilds manyNotes as template.replace('@@NOTES@@', '[' + notes joined by ',' + ']'), note k = {"t":2,"lane":k%6,"type":"tap"}
var tmplObj = clone(base); tmplObj.analysis.charts.hard.notes = '@@NOTES@@';
var TEMPLATE = JSON.stringify(tmplObj).replace('"@@NOTES@@"', '@@NOTES@@');
generated.forEach(function (g) {
  var text = g.gen === 'manyNotes' ? genMany(g.n) : '{"pad":"' + 'x'.repeat(g.n) + '"}';
  if (g.gen === 'manyNotes') {
    var parts = []; for (var i = 0; i < g.n; i++) parts.push(JSON.stringify({ t: 2, lane: i % 6, type: 'tap' }));
    if (TEMPLATE.replace('@@NOTES@@', '[' + parts.join(',') + ']') !== text) throw new Error('template mismatch');
    g.template = TEMPLATE;
  }
  g.length = text.length;
  var r = C.parseChartFile(text, D);
  // keep the expected small: ok + error, or ok + note counts
  g.expected = r.ok ? { ok: true, counts: ['easy', 'normal', 'hard', 'expert'].map(function (d) { return r.analysis.charts[d].notes.length; }) } : r;
});

// ---- other pure functions ----
var N = function (s) { return { $num: s }; };
function dec(v) {
  if (v && typeof v === 'object' && !Array.isArray(v)) {
    if ('$num' in v) return Number(v.$num);
    if ('$f64' in v) { var b = Buffer.from(v.$f64, 'base64'); var a = Array.from(new Float64Array(b.buffer, b.byteOffset, b.length / 8)); return v.$one ? a[0] : a; }
    if ('$undef' in v) return undefined;
    var o = {}; Object.keys(v).forEach(function (k) { o[k] = dec(v[k]); }); return o;
  }
  if (Array.isArray(v)) return v.map(dec);
  return v;
}
var bpmInputs = [120, 174.5, 123.456, 128.125, 1.005, 2.675, 99.995, 0.005, 0.004, 0.015, 40, 300, 39.999, 300.0001, 0, -5, -0.004,
  N('NaN'), N('Infinity'), N('-Infinity'), '120', null, true, false, [120], 1e-7, 1e15, 123456789.987, 7, 60.0000001, 59.999999];
var formatBpm = bpmInputs.map(function (v) { return { input: v, expected: C.formatBpm(dec(v)) }; });
var isValidBpm = bpmInputs.map(function (v) { return { input: v, expected: C.isValidBpm(dec(v)) }; });

var fileNames = ['Artist - Title.mp3', 'Artist – Title.ogg', 'Artist — Title.wav', 'A-B.mp3', 'A - B - C.mp3', 'NoArtist.mp3',
  'My_Song_Name.mp3', 'My_Song - X.mp3', 'Artist_-_Title.mp3', '아이유 - 좋은 날.mp3', '  spaced  -  name  .flac',
  '.mp3', '', 'noext', 'archive.tar.gz', 'name.verylongext', 'name.abcdef', 'name.abcdefg', 'dots.in.name.mp3',
  'dir/Artist - Title.mp3', 'Artist  -Title.mp3', 'Artist -  Title.mp3', 'Artist\t-\tTitle.wav', 'a__b___c.wav',
  'Artist - .mp3', ' - Title.mp3', 'x.', 'Track 01.MP3', 'Ünïcödé — Sóng.opus', 'A\u3000-\u3000B.mp3', 'A\u00a0- B.mp3', '___.mp3'];
var parseFileName = fileNames.map(function (n) { return { input: n, expected: plain(C.parseFileName(n)) }; });

var longT = '가나다라마바사아자차카타파하'.repeat(12);
var cfnInputs = [['Title', 'Artist'], ['Title', ''], ['', ''], ['', 'Artist'], ['a/b:c*?"<x>|', ' Art\\ist\n '], ['  many   spaces\there ', 'x'],
  ['...dots...', ''], ['. . .', ''], ['...', '...'], ['제목', '가수'], [longT, '아티스트'], ['T'.repeat(200), ''], ['ok', 'A'.repeat(117) + ' .'],
  ['tab\u0001soh\u007fdel', 'ctl\u001f'], ['wide\u3000space', 'nb\u00a0sp'], ['🎵 emoji', 'x'], ['trail.', 'lead'], ['\u3000', '\u3000'],
  ['a\u2028b', 'c\ufeffd'], ['x\\y', 'p|q']];
var chartFileName = cfnInputs.map(function (p) { return { title: p[0], artist: p[1], expected: C.chartFileName(p[0], p[1]) }; });

var clicks = []; for (var i = 0; i < 24; i++) clicks.push(10 + i * 0.6);
var meas = clicks.slice(4, 20);
var calibInputs = [
  ['late 35', meas.map(function (c) { return c + 0.035; }), clicks, {}],
  ['early 20', meas.map(function (c) { return c - 0.02; }), clicks, {}],
  ['outliers', meas.map(function (c, i) { return c + (i < 2 ? 0.25 : i === 2 ? -0.29 : 0.03); }), clicks, {}],
  ['too few', meas.slice(0, 5).map(function (c) { return c + 0.03; }), clicks, {}],
  ['none', [], clicks, {}],
  ['no clicks', meas, [], {}],
  ['mixed jitter', meas.map(function (c, i) { return c + 0.01 * ((i * 7) % 5) - 0.012; }), clicks, {}],
  ['even count median', meas.slice(0, 12).map(function (c, i) { return c + 0.001 * i; }), clicks, {}],
  ['half ms rounding', meas.map(function (c) { return c + 0.0125; }), clicks, {}],
  ['negative half rounding', meas.map(function (c) { return c - 0.0125; }), clicks, {}],
  ['negative .5 rounding', meas.map(function (c, i) { return c + (i % 2 ? -0.020 : -0.021); }), clicks, {}],
  ['non-numbers in taps', meas.map(function (c, i) { return i === 0 ? 'x' : i === 1 ? null : i === 2 ? N('NaN') : i === 3 ? N('Infinity') : c + 0.02; }), clicks, {}],
  ['non-numbers in clicks', meas.map(function (c) { return c + 0.02; }), clicks.map(function (c, i) { return i % 3 === 0 ? 'y' : i % 3 === 1 ? N('NaN') : c; }), {}],
  ['opts outlier 10', meas.map(function (c, i) { return c + (i % 4 === 0 ? 0.015 : 0.005); }), clicks, { outlierMs: 10 }],
  ['opts minValid 3', meas.slice(0, 4).map(function (c) { return c + 0.04; }), clicks, { minValid: 3 }],
  ['opts minValid 0 → 1', [clicks[5] + 0.01], clicks, { minValid: 0 }],
  ['opts minValid -5', [], clicks, { minValid: -5 }],
  ['opts string ignored', meas.map(function (c) { return c + 0.25; }), clicks, { outlierMs: '500', minValid: '1' }],
  ['opts NaN ignored', meas.map(function (c) { return c + 0.03; }), clicks, { outlierMs: N('NaN'), minValid: N('NaN') }],
  ['opts Infinity outlier', meas.map(function (c) { return c + 0.25; }), clicks, { outlierMs: N('Infinity') }],
  ['taps not array', 'abc', clicks, {}],
  ['clicks not array', meas, 5, {}],
  ['huge offset clamps', meas.map(function (c) { return c + 0.299; }), clicks.map(function (c) { return c * 3; }), { outlierMs: 1000 }],
  ['huge negative clamps', meas.map(function (c) { return c - 0.299; }), clicks, { outlierMs: 1000 }],
  ['tie nearest picks first', [10.3], [10, 10.6], { minValid: 1 }],
  ['exact outlier boundary', meas.map(function (c) { return c + 0.2; }), clicks, {}],
  ['unsorted clicks', meas.map(function (c) { return c + 0.03; }), clicks.slice().reverse(), {}]
];
// exact doubles: Godot's JSON number reader can be 1 ulp off, which flips .5 roundings → carry float64 bytes as base64
function f64(arr) { var f = Float64Array.from(arr); return Buffer.from(f.buffer, f.byteOffset, f.byteLength).toString('base64'); }
function encExact(v) {
  if (Array.isArray(v)) {
    if (v.every(function (x) { return typeof x === 'number' && isFinite(x); })) return { $f64: f64(v) };
    return v.map(encExact);
  }
  if (typeof v === 'number' && isFinite(v)) return { $f64: f64([v]), $one: true };
  return enc(v);
}
var calibrate = calibInputs.map(function (c) {
  var taps = dec(enc(c[1])), clicks = dec(enc(c[2])), opts = dec(enc(c[3]));
  return { label: c[0], taps: encExact(taps), clicks: encExact(clicks), opts: enc(c[3]), expected: plain(C.calibrateOffset(taps, clicks, opts)) };
});

var smallAn = { bpm: 120, duration: 61.5, offset: 0.1, previewStart: 3, charts: {} };
var exportInputs = [
  [{ title: 'T', artist: 'A', duration: 60, bpmOverride: 150, offsetMs: -12 }, smallAn],
  [{ title: 'T', artist: 'A', duration: N('NaN'), bpmOverride: 500, offsetMs: 'x' }, smallAn],
  [{ title: 'T', artist: 'A', bpmOverride: 39.9, offsetMs: N('Infinity') }, smallAn],
  [{}, smallAn],
  [{ title: 'T', artist: 'A', duration: N('Infinity') }, { bpm: 120, duration: N('NaN'), charts: {} }],
  [{ title: '', artist: '', duration: 0, bpmOverride: 40, offsetMs: 0 }, smallAn],
  [{ title: 5, artist: 7, bpmOverride: '120', duration: '60' }, smallAn],
  [{ title: 'T', bpmOverride: 300 }, smallAn]
];
var makeExport = exportInputs.map(function (p) { return { meta: p[0], analysis: p[1], expected: plain(C.makeChartExport(dec(p[0]), dec(p[1]))) }; });

var out = {
  note: 'generated by make-fixtures.js from js/core.js — do not edit by hand',
  fileDuration: D,
  parseChartFile: chartCases,
  generated: generated,
  formatBpm: formatBpm,
  isValidBpm: isValidBpm,
  parseFileName: parseFileName,
  chartFileName: chartFileName,
  calibrateOffset: calibrate,
  makeChartExport: makeExport
};
fs.writeFileSync(path.join(__dirname, 'web_cases.json'), JSON.stringify(out));
console.log('web_export.pbchart.json', exportText.length, 'bytes;', 'cases:', chartCases.length, 'chart,', generated.length, 'generated,',
  formatBpm.length, 'bpm,', parseFileName.length, 'file names,', chartFileName.length, 'chart file names,', calibrate.length, 'calib,', makeExport.length, 'export');
console.log('notes:', ['easy', 'normal', 'hard', 'expert'].map(function (d) { return analysis.charts[d].notes.length; }).join('/'));
