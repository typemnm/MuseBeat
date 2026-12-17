'use strict';
/*
 * PRISMA BEAT — Godot 포트용 채보 생성기 골든 데이터 생성기 (Node, 의존성 없음)
 *
 *   node godot/tools/make-golden.js          (저장소 어디서 실행해도 됨)
 *
 * 웹 테스트(test/chartgen-test.js)가 쓰는 합성 음원마다
 *   godot/tests/golden/<name>.f32   모노 float32 little-endian 원본 샘플 (git 제외, 매번 다시 만듦)
 *   godot/tests/golden/<name>.json  웹 구현(js/chartgen-core.js)의 분석 결과 (커밋)
 * 를 쓴다. JSON의 cases[]는 같은 음원을 옵션(수동 BPM)만 바꿔 분석한 결과들이다.
 *   truth  합성 음원의 정답(템포, 첫 박, 실제 온셋, 무음 인트로·브레이크다운)
 *   exact  비트 단위 비교용 float64 값(base64). Godot의 JSON 숫자 파싱은 정확히 반올림되지 않는다.
 * 그리고 godot/tests/golden/literals.json(채보 생성기 스크립트의 실수 리터럴과 V8 Math 함수 기준값)을 쓴다.
 * Godot 쪽 godot/tests/chartgen_golden_test.gd가 같은 .f32를 PBChartGenCore.analyze로 분석해 단계별로 비교하고,
 * godot/tests/chartgen_rules_test.gd가 웹 test/chartgen-test.js의 규칙 검사를 같은 음원에 적용한다.
 *
 *   node godot/tools/make-golden.js a d literals   이름을 주면 그것만 다시 만든다
 * chartgen_core.gd나 js_math.gd의 실수 리터럴을 바꾸면 `node godot/tools/make-golden.js literals`를 다시 실행한다.
 */
var fs = require('fs');
var path = require('path');
var core = require(path.join(__dirname, '..', '..', 'js', 'chartgen-core.js'));
var S = require(path.join(__dirname, '..', '..', 'test', 'chartgen-synth.js'));

var SR = 22050;
var OUT = path.join(__dirname, '..', 'tests', 'golden');
fs.mkdirSync(OUT, { recursive: true });

function noiseTrack() {
  var r = S.rngFactory(9), x = new Float32Array(SR * 30);
  for (var i = 0; i < x.length; i++) x[i] = (r() - 0.5) * 0.3;
  return x;
}
function tinyTrack() {
  return new Float32Array(SR * 1).map(function (v, i) { return Math.sin(i * 0.1) * 0.5; });
}

// name, make() -> Track(.x 샘플) 또는 Float32Array, sr, cases(opts), debug(첫 케이스만)
var TRACKS = [
  { name: 'a', make: function () { return S.trackA(SR); }, cases: [{}], debug: true },
  { name: 'b', make: function () { return S.trackB(SR); }, cases: [{}], debug: true },
  { name: 'c', make: function () { return S.trackC(SR); }, cases: [{}], debug: true },
  { name: 'd', make: function () { return S.trackD(SR); }, debug: true,
    cases: [{}, { bpm: 256 }, { bpm: 128.03 }, { bpm: 127.5 }] },
  { name: 'b30', make: function () { return S.trackB(SR, 30, 5); }, cases: [{}] },
  { name: 'a60', make: function () { return S.trackA(SR, 60, 5); }, debug: true,
    cases: [{}, { bpm: 240 }, { bpm: 60 }, { bpm: 120.03 }, { bpm: 119.5 }, { bpm: 40 }, { bpm: 300 }] },
  { name: 'b45', make: function () { return S.trackB(SR, 45, 6); }, debug: true,
    cases: [{}, { bpm: 87 }, { bpm: 174.5 }] },
  { name: 'silence20', make: function () { return new Float32Array(SR * 20); }, cases: [{}] },
  { name: 'silence10', make: function () { return new Float32Array(SR * 10); }, cases: [{ bpm: 133 }] },
  { name: 'tiny', make: tinyTrack, cases: [{}] },
  { name: 'noise', make: noiseTrack, cases: [{}], debug: true },
  { name: 'a48k', sr: 48000, make: function () { return S.trackA(48000, 40, 3); }, cases: [{}], debug: true },
  { name: 'a240', make: function () { return S.trackA(SR, 240, 77); }, cases: [{}], debug: true }
];

// Godot의 JSON 숫자 파싱은 정확히 반올림되지 않으므로(최대 몇 ulp 차이), 비트 단위 비교가 필요한 값은
// float64 little-endian 바이트를 base64로 함께 넣는다(Marshalls.base64_to_raw(..).to_float64_array()).
function b64(arr) {
  var f = Float64Array.from(arr);
  return Buffer.from(f.buffer, f.byteOffset, f.byteLength).toString('base64');
}
function exactOf(a, d) {
  var e = { result: b64([a.bpm, a.bpmAuto, a.offset, a.duration, a.previewStart]) };
  if (d) {
    e.onsets = b64(d.onsets);
    e.strength = b64(d.onsetInfo.map(function (o) { return o.strength; }));
    e.pitch = b64(d.onsetInfo.map(function (o) { return o.pitch; }));
    e.sus8 = b64(d.onsetInfo.map(function (o) { return o.sus8; }));
    e.scalars = b64([d.tempo.bpm, d.tempo.period, d.tempo.phase, d.grid.T, d.grid.a, d.noteStart, d.noteEnd,
      d.activeDur, d.busy, d.rate, d.firstActive, d.lastActive, d.tempo.autoBpm]);
  }
  return e;
}

function debugSubset(d) {
  // onsetInfo(온셋별 전체 특징)는 크므로 뺀다. 나머지는 단계별 비교에 쓴다.
  return {
    onsets: d.onsets,
    onsetStrength: d.onsetInfo.map(function (o) { return o.strength; }),
    onsetPitch: d.onsetInfo.map(function (o) { return o.pitch; }),
    onsetSus8: d.onsetInfo.map(function (o) { return o.sus8; }),
    tempo: d.tempo, grid: d.grid,
    noteStart: d.noteStart, noteEnd: d.noteEnd, activeDur: d.activeDur, busy: d.busy, rate: d.rate,
    firstActive: d.firstActive, lastActive: d.lastActive, info: d.info
  };
}

var only = process.argv.slice(2);
TRACKS.forEach(function (tk) {
  if (only.length && only.indexOf(tk.name) < 0) return;
  var sr = tk.sr || SR;
  var made = tk.make();
  var x = made instanceof Float32Array ? made : made.x;
  // 합성 음원의 정답(웹 테스트가 쓰는 값): 템포, 첫 박, 실제 온셋 시각, 무음 인트로·브레이크다운 구간
  var truth = null;
  if (!(made instanceof Float32Array)) {
    truth = { bpm: made.bpm, t0: made.t0, onsets: made.onsets.map(function (o) { return o.t; }) };
    if (made.musicStart !== undefined) { truth.musicStart = made.musicStart; truth.breakdown = made.breakdown; }
  }
  fs.writeFileSync(path.join(OUT, tk.name + '.f32'), Buffer.from(x.buffer, x.byteOffset, x.byteLength));
  var cases = tk.cases.map(function (opts, ci) {
    var progress = [];
    var o = { onProgress: function (p, l) { progress.push([p, l]); } };
    if (opts.bpm !== undefined) o.bpm = opts.bpm;
    var dbg = !!(tk.debug && ci === 0);
    if (dbg) o.debug = true;
    var t0 = Date.now();
    var a = core.analyze(x, sr, o);
    var ms = Date.now() - t0;
    var c = { opts: opts, ms: ms, progress: progress, exact: exactOf(a, a.debug) };
    c.exact.progress = b64(progress.map(function (e) { return e[0]; }));
    if (a.debug) { c.debug = debugSubset(a.debug); delete a.debug; }
    c.analysis = a;
    return c;
  });
  var doc = { name: tk.name, sampleRate: sr, samples: x.length, coreVersion: core.VERSION, truth: truth, cases: cases };
  fs.writeFileSync(path.join(OUT, tk.name + '.json'), JSON.stringify(doc) + '\n');
  console.log(tk.name + ': ' + x.length + ' samples @' + sr + ', ' + cases.length + ' case(s), ' +
    cases.map(function (c) { return c.ms + 'ms'; }).join(' '));
});

// ---------------------------------------------------------------- 리터럴·수학 함수 기준값 (literals.json)
// Godot의 실수 리터럴 파싱은 정확히 반올림되지 않는 경우가 있다(긴 리터럴에서 확인). 채보 생성기 스크립트의
// 실수 리터럴을 JS(정확한 파서)로 읽은 float64 비트와, V8 Math.log/exp/pow/sin/cos의 기준값을 남긴다.
// tests/chartgen_rules_test.gd가 같은 규칙으로 리터럴을 다시 뽑아 목록이 같은지 보고, 컴파일한 값과 비트를 비교한다.
var LIT_RE = /(?<![\w.])(\d+\.\d+(?:e[-+]?\d+)?|\d+e[-+]?\d+)(?![\w.])/g;
function literalsOf(src) {
  var out = [];
  src.split('\n').forEach(function (line) {
    var code = line.replace(/"[^"]*"/g, '""');
    var h = code.indexOf('#');
    if (h >= 0) code = code.slice(0, h);
    var m;
    LIT_RE.lastIndex = 0;
    while ((m = LIT_RE.exec(code))) if (out.indexOf(m[1]) < 0) out.push(m[1]);
  });
  return out.sort();
}
if (!only.length || only.indexOf('literals') >= 0) {
  var lit = {};
  ['chartgen_core.gd', 'js_math.gd'].forEach(function (f) {
    var l = literalsOf(fs.readFileSync(path.join(__dirname, '..', 'chartgen', f), 'utf8'));
    lit[f] = { literals: l, bits: b64(l.map(Number)) };
  });
  var xs = [1e-12, 1e-9, 0.5, 1, 1.5, 2, Math.E, 10, 123.456, 1e6, 3.7e10, 0.3333333333333333, 1 + 1e-12, 87.5 / 120, 2.302585092994046];
  var ys = [-745.1, -20, -1.5, -0.5, 1e-10, 0.25, 0.6931471805599453, 1, 2.5, 7.123, 50, 300.5, 709.7];
  var as = [0, 1e-8, 0.1, 0.7853981633974483, 1, 1.5707963267948966, 2, 3.141592653589793, 4.5, 6.283185307179586, 10, 100.25, 12345.678, -0.3, -3.3];
  var pw = [[10, -0.05], [10, 0.3], [2, 0.5], [2, -1.3], [200, 0.25], [1.0594630943592953, 7], [0.5, 1.7], [120, 1 / 3], [3, 2]];
  lit.math = {
    log: { x: b64(xs), y: b64(xs.map(Math.log)) },
    exp: { x: b64(ys), y: b64(ys.map(Math.exp)) },
    sin: { x: b64(as), y: b64(as.map(Math.sin)) },
    cos: { x: b64(as), y: b64(as.map(Math.cos)) },
    pow: { x: b64(pw.map(function (p) { return p[0]; })), e: b64(pw.map(function (p) { return p[1]; })),
      y: b64(pw.map(function (p) { return Math.pow(p[0], p[1]); })) }
  };
  fs.writeFileSync(path.join(OUT, 'literals.json'), JSON.stringify(lit) + '\n');
  console.log('literals: chartgen_core.gd ' + lit['chartgen_core.gd'].literals.length + ', js_math.gd ' +
    lit['js_math.gd'].literals.length + ' literal(s)');
}
