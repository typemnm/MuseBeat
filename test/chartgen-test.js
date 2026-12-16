'use strict';
/*
 * PRISMA BEAT — chartgen Node test.
 * Synthesises test audio, runs PB.ChartGenCore.analyze and checks:
 *   tempo / phase accuracy, onset alignment, density per difficulty,
 *   playability constraints (independent validator), holds/flicks ratios,
 *   level ranges, determinism, worker-source reproducibility, runtime.
 * Run: node test/chartgen-test.js
 */
var path = require('path');
var core = require(path.join(__dirname, '..', 'js', 'chartgen-core.js'));
var S = require(path.join(__dirname, 'chartgen-synth.js'));

var SR = 22050;
var DIFFS = ['easy', 'normal', 'hard', 'expert'];
var DENS = { easy: [1.3, 1.8], normal: [2.2, 3.0], hard: [3.5, 4.5], expert: [5.0, 6.5] };
var JACK = { easy: 0.45, normal: 0.30, hard: 0.20, expert: 0.16 };
var LEVEL = { easy: [5, 9], normal: [10, 15], hard: [16, 22], expert: [23, 30] };
var FLICK = { easy: [0, 0.03], normal: [0.05, 0.10], hard: [0.05, 0.10], expert: [0.05, 0.10] };

var failures = [];
var checks = 0;
function check(cond, msg) {
  checks++;
  if (!cond) { failures.push(msg); console.log('  FAIL: ' + msg); }
}

function hand(l) { return l < 3 ? 0 : 1; }

// ---------------------------------------------------------------- validator
// Independent re-implementation of the SPEC playability rules.
function validate(chart, duration) {
  var errs = [], n = chart.notes, d = chart.difficulty, i, j, EPS = 1e-4;
  if (chart.version !== 1) errs.push('version');
  for (i = 0; i < n.length; i++) {
    var a = n[i];
    if (typeof a.t !== 'number' || !isFinite(a.t)) errs.push('t NaN');
    if (i > 0 && a.t < n[i - 1].t) errs.push('unsorted at ' + i);
    if (!(a.lane >= 0 && a.lane <= 5 && Math.floor(a.lane) === a.lane)) errs.push('bad lane ' + a.lane);
    if (['tap', 'flick', 'hold'].indexOf(a.type) < 0) errs.push('bad type ' + a.type);
    if (a.type === 'hold' && !(a.dur >= 0.4 - EPS && a.dur <= 4 + EPS)) errs.push('hold dur ' + a.dur);
    if (a.type !== 'hold' && a.dur !== undefined) errs.push('dur on non-hold');
    if (a.t < 1.5 - EPS) errs.push('note before 1.5s at ' + a.t);
    if (a.t + (a.dur || 0) > duration + EPS) errs.push('note past end');
  }
  // simultaneous groups
  for (i = 0; i < n.length;) {
    j = i;
    while (j < n.length && Math.abs(n[j].t - n[i].t) < 0.001) j++;
    var g = n.slice(i, j);
    if (d === 'easy' && g.length > 1) errs.push('easy chord at ' + n[i].t);
    if (g.length > 2) errs.push('>2 simultaneous at ' + n[i].t);
    if (g.length === 2 && hand(g[0].lane) === hand(g[1].lane)) errs.push('chord same hand at ' + n[i].t);
    if (g.length === 2 && g[0].lane === g[1].lane) errs.push('chord same lane');
    i = j;
  }
  // same lane: overlap / jack / flick gap
  for (var L = 0; L < 6; L++) {
    var ln = n.filter(function (x) { return x.lane === L; });
    for (i = 1; i < ln.length; i++) {
      var p = ln[i - 1], q = ln[i];
      var end = p.t + (p.type === 'hold' ? p.dur : 0);
      if (q.t < end - EPS) errs.push('overlap lane ' + L + ' at ' + q.t);
      else if (q.t - end < JACK[d] - EPS) errs.push('jack lane ' + L + ' at ' + q.t + ' gap ' + (q.t - end).toFixed(3));
      if (p.type === 'flick' && q.t - p.t < 0.25 - EPS) errs.push('note within 0.25s after flick at ' + q.t);
    }
  }
  // holds: only opposite hand while active; no other hold; max simultaneous 2
  for (i = 0; i < n.length; i++) {
    var h = n[i];
    if (h.type !== 'hold') continue;
    for (j = 0; j < n.length; j++) {
      if (j === i) continue;
      var x = n[j];
      if (x.t < h.t - EPS || x.t > h.t + h.dur + EPS) continue;
      if (hand(x.lane) === hand(h.lane)) errs.push('same-hand note during hold at ' + x.t);
      if (x.type === 'hold') errs.push('overlapping holds at ' + x.t);
    }
    // count simultaneous at every note time within hold
    for (j = i + 1; j < n.length && n[j].t <= h.t + h.dur; j++) {
      var cnt = 1, k = j;
      while (k < n.length && Math.abs(n[k].t - n[j].t) < 0.001) { cnt++; k++; }
      if (cnt > 2) errs.push('>2 simultaneous incl. hold at ' + n[j].t);
    }
  }
  return errs;
}

// ---------------------------------------------------------------- helpers
function nearestErr(times, t) {
  var lo = 0, hi = times.length - 1;
  while (lo < hi) { var m = (lo + hi) >> 1; if (times[m] < t) lo = m + 1; else hi = m; }
  var best = Math.abs(times[lo] - t);
  if (lo > 0) best = Math.min(best, Math.abs(times[lo - 1] - t));
  return best;
}
function median(a) { var b = a.slice().sort(function (x, y) { return x - y; }); return b.length ? b[b.length >> 1] : NaN; }
function pctl(a, p) { var b = a.slice().sort(function (x, y) { return x - y; }); return b.length ? b[Math.floor(p * (b.length - 1))] : NaN; }

function patternStats(notes) {
  // hand split, same-lane consecutive repeats, fast same-hand ratio, longest same-hand fast run
  var left = 0, right = 0, rep = 0, fast = 0, fastSame = 0, run = 1, maxRun = 1;
  var lanes = [0, 0, 0, 0, 0, 0];
  var prev = null;
  for (var i = 0; i < notes.length; i++) {
    var n = notes[i];
    lanes[n.lane]++;
    if (hand(n.lane) === 0) left++; else right++;
    if (prev && n.t > prev.t + 0.001) {
      if (n.lane === prev.lane) rep++;
      if (n.t - prev.t < 0.2) {
        fast++;
        if (hand(n.lane) === hand(prev.lane)) { fastSame++; run++; if (run > maxRun) maxRun = run; } else run = 1;
      } else run = 1;
    }
    prev = n;
  }
  return { leftPct: 100 * left / Math.max(1, notes.length), repPct: 100 * rep / Math.max(1, notes.length),
    fastSamePct: fast ? 100 * fastSame / fast : 0, maxFastRun: maxRun, lanes: lanes, maxSingleRun: singleHandRun(notes) };
}

// Longest run of consecutive single (non-chord) notes on one hand, at any speed.
// A chord ends the run; notes played while a hold on the other hand is active
// (until hold end + 0.08 s, the generator's hold-hand window) are forced to that
// hand by the hold rule and are exempt (they also end the run).
function singleHandRun(notes) {
  var run = 0, maxRun = 0, prevHand = -1, holdHand = -1, holdEnd = -1, i = 0;
  while (i < notes.length) {
    var j = i;
    while (j < notes.length && Math.abs(notes[j].t - notes[i].t) < 0.001) j++;
    var t = notes[i].t;
    if (j - i > 1) { run = 0; prevHand = -1; }
    else if (holdHand >= 0 && t < holdEnd + 0.08 && hand(notes[i].lane) !== holdHand) { run = 0; prevHand = -1; }
    else {
      var h = hand(notes[i].lane);
      if (h === prevHand) run++; else { run = 1; prevHand = h; }
      if (run > maxRun) maxRun = run;
    }
    for (var k = i; k < j; k++) if (notes[k].type === 'hold') { holdHand = hand(notes[k].lane); holdEnd = notes[k].t + notes[k].dur; }
    i = j;
  }
  return maxRun;
}

function pad(s, n) { s = String(s); while (s.length < n) s += ' '; return s; }
function lpad(s, n) { s = String(s); while (s.length < n) s = ' ' + s; return s; }

// ---------------------------------------------------------------- main
var rows = [];
var tracks = [
  { name: '(a) 120 drums+melody', make: S.trackA, octaveForced: false },
  { name: '(b) 174 dense', make: S.trackB },
  { name: '(c) 87 sparse+sustain', make: S.trackC },
  { name: '(d) intro+breakdown', make: S.trackD }
];

console.log('PRISMA BEAT chartgen test (core v' + core.VERSION + ')\n');

tracks.forEach(function (tk) {
  console.log('Track ' + tk.name);
  var T = tk.make(SR);
  var t0 = Date.now();
  var progress = [];
  var A = core.analyze(T.x, SR, { debug: true, onProgress: function (p, l) { progress.push([p, l]); } });
  var ms = Date.now() - t0;
  var dbg = A.debug;
  var dur = T.x.length / SR;

  // progress sanity
  var mono = progress.every(function (p, i) { return i === 0 || p[0] >= progress[i - 1][0]; });
  check(mono && progress.length > 5 && progress[progress.length - 1][0] === 1, tk.name + ': progress monotonic & ends at 1');
  check(progress.every(function (p) { return /[가-힣]/.test(p[1]); }), tk.name + ': Korean stage labels');

  // tempo
  var bpmErr = Math.abs(A.bpm - T.bpm) / T.bpm;
  check(bpmErr < 0.02, tk.name + ': BPM ' + A.bpm + ' vs ' + T.bpm);
  check(A.bpm >= 70 && A.bpm < 200, tk.name + ': BPM within 70..200');
  var P = 60 / T.bpm;
  var ph = ((A.offset - T.t0) % P + P * 1.5) % P - P / 2;
  check(Math.abs(ph) < 0.015, tk.name + ': phase error ' + (ph * 1000).toFixed(1) + 'ms');
  check(A.offset >= 0 && A.offset < 60 / A.bpm + 1e-6, tk.name + ': offset in [0, beat)');
  check(Math.abs(A.duration - dur) < 0.01, tk.name + ': duration');
  check(A.previewStart >= 0 && A.previewStart <= Math.max(0, dur - 15) + 0.01, tk.name + ': previewStart range ' + A.previewStart);

  var trueTimes = T.onsets.map(function (o) { return o.t; }).sort(function (a, b) { return a - b; });
  var activeDur = dbg.activeDur;

  DIFFS.forEach(function (d) {
    var c = A.charts[d], notes = c.notes, inf = dbg.info[d];
    check(c.difficulty === d, tk.name + ' ' + d + ': difficulty field');
    var errs = validate(c, dur);
    check(errs.length === 0, tk.name + ' ' + d + ': constraints (' + errs.slice(0, 3).join('; ') + ')');
    var errs2 = core.validateChart(c, dur);
    check(errs2.length === 0, tk.name + ' ' + d + ': core.validateChart (' + errs2.slice(0, 3).join('; ') + ')');
    var dens = notes.length / activeDur;
    var rng = DENS[d];
    if (!inf.limited) check(dens >= rng[0] - 1e-9 && dens <= rng[1] + 1e-9, tk.name + ' ' + d + ': density ' + dens.toFixed(2) + ' in ' + rng);
    else check(dens <= rng[1], tk.name + ' ' + d + ': onset-limited density ' + dens.toFixed(2) + ' not above range');
    var errsMs = notes.map(function (n) { return nearestErr(trueTimes, n.t) * 1000; });
    var med = median(errsMs);
    check(med < 25, tk.name + ' ' + d + ': median onset alignment ' + med.toFixed(1) + 'ms');
    var holds = notes.filter(function (n) { return n.type === 'hold'; }).length;
    var flicks = notes.filter(function (n) { return n.type === 'flick'; }).length;
    var chords = 0;
    for (var i = 1; i < notes.length; i++) if (Math.abs(notes[i].t - notes[i - 1].t) < 0.001) chords++;
    var hr = holds / Math.max(1, notes.length), fr = flicks / Math.max(1, notes.length);
    check(hr <= 0.15 + 1e-9, tk.name + ' ' + d + ': hold ratio ' + (hr * 100).toFixed(1) + '% <= 15%');
    if (!inf.holdLimited) check(hr >= 0.08 - 1e-9, tk.name + ' ' + d + ': hold ratio ' + (hr * 100).toFixed(1) + '% >= 8% (not sustain-limited)');
    else check(hr >= 0.04, tk.name + ' ' + d + ': sustain-limited hold ratio ' + (hr * 100).toFixed(1) + '% >= 4%');
    check(fr >= FLICK[d][0] - 1e-9 && fr <= FLICK[d][1] + 1e-9, tk.name + ' ' + d + ': flick ratio ' + (fr * 100).toFixed(1) + '%');
    check(c.level >= LEVEL[d][0] && c.level <= LEVEL[d][1], tk.name + ' ' + d + ': level ' + c.level);
    var ps = patternStats(notes);
    check(ps.leftPct > 30 && ps.leftPct < 70, tk.name + ' ' + d + ': hand balance ' + ps.leftPct.toFixed(0) + '% left');
    check(ps.leftPct >= 44 && ps.leftPct <= 56, tk.name + ' ' + d + ': left-hand share ' + ps.leftPct.toFixed(1) + '% in 44..56');
    if (d === 'hard' || d === 'expert') check(ps.maxSingleRun <= 3, tk.name + ' ' + d + ': max same-hand single-note run ' + ps.maxSingleRun + ' <= 3');
    check(Math.min.apply(null, ps.lanes) > 0.04 * notes.length, tk.name + ' ' + d + ': every lane used (' + ps.lanes.join(',') + ')');
    rows.push({
      track: tk.name, diff: d, bpm: A.bpm, trueBpm: T.bpm, ph: ph * 1000, n: notes.length, dens: dens, lim: inf.limited,
      med: med, p90: pctl(errsMs, 0.9), hold: hr * 100, flick: fr * 100, chord: 100 * chords / Math.max(1, notes.length),
      level: c.level, viol: errs.length, ps: ps, ms: ms
    });
  });

  // determinism
  var B = core.analyze(T.x, SR, { debug: false });
  delete A.debug;
  check(JSON.stringify(A) === JSON.stringify(B), tk.name + ': deterministic (two runs identical)');

  // track-specific checks
  if (T.musicStart) {
    var all = [];
    DIFFS.forEach(function (d) { all = all.concat(B.charts[d].notes); });
    var early = all.filter(function (n) { return n.t < T.musicStart - 0.05; }).length;
    check(early === 0, tk.name + ': no notes in silent intro (' + early + ')');
    check(B.previewStart >= T.musicStart - 0.5 && !(B.previewStart > T.breakdown[0] - 5 && B.previewStart < T.breakdown[1]),
      tk.name + ': previewStart avoids intro/breakdown (' + B.previewStart + ')');
    DIFFS.forEach(function (d) {
      var ns = B.charts[d].notes;
      var bd = ns.filter(function (n) { return n.t >= T.breakdown[0] && n.t < T.breakdown[1]; }).length / (T.breakdown[1] - T.breakdown[0]);
      var loud = ns.filter(function (n) { return n.t >= 20 && n.t < 40; }).length / 20;
      check(bd < loud * 0.8, tk.name + ' ' + d + ': breakdown sparser (' + bd.toFixed(2) + ' vs ' + loud.toFixed(2) + ' nps)');
      if (d !== 'easy') check(bd > 0, tk.name + ' ' + d + ': breakdown not empty');
    });
  }
});

// ---------------------------------------------------------------- worker source reproducibility
(function () {
  console.log('Worker-source reproducibility');
  var src = core.__source();
  var fresh = new Function('return ' + src + ';')();
  var T = S.trackB(SR, 30, 5);
  var a = JSON.stringify(core.analyze(T.x, SR));
  var b = JSON.stringify(fresh.analyze(T.x, SR));
  check(a === b, 'factory source re-evaluated in isolation gives identical result');
  // generator stepping (main-thread fallback path) gives identical result
  var it = core.analyzeIter(T.x, SR, {}), r, steps = 0;
  while (!(r = it.next()).done) steps++;
  check(JSON.stringify(r.value) === a, 'analyzeIter stepping identical (' + steps + ' steps)');
})();

// ---------------------------------------------------------------- manual BPM override
(function () {
  console.log('Manual BPM override');
  var TA = S.trackA(SR, 60, 5), TB = S.trackB(SR, 45, 6), TD = S.trackD(SR);
  function chartsValid(a, dur, label) {
    DIFFS.forEach(function (d) {
      var e1 = validate(a.charts[d], dur), e2 = core.validateChart(a.charts[d], dur);
      check(e1.length === 0 && e2.length === 0, label + ' ' + d + ': charts valid (' + e1.concat(e2).slice(0, 3).join('; ') + ')');
    });
  }
  // beat grid of the analysis lands on the true beats (period = finer of the two tempi)
  function gridPhaseMs(a, T) {
    var P = 60 / Math.max(a.bpm, T.bpm);
    return (((a.offset - T.t0) % P + P * 1.5) % P - P / 2) * 1000;
  }
  var autoA = core.analyze(TA.x, SR), autoJA = JSON.stringify(autoA);
  var autoB = core.analyze(TB.x, SR);
  var autoD = core.analyze(TD.x, SR);
  check(Math.abs(autoA.bpm - 120) / 120 < 0.02 && autoA.bpmAuto === autoA.bpm, 'no override: bpmAuto === bpm (' + autoA.bpmAuto + ')');
  check(autoB.bpmAuto === autoB.bpm && autoD.bpmAuto === autoD.bpm, 'no override: bpmAuto === bpm on other tracks');

  var cases = [
    { T: TA, auto: autoA, bpm: 240, name: '120 track, bpm 240 (x2)' },
    { T: TA, auto: autoA, bpm: 60, name: '120 track, bpm 60 (/2, below 70)' },
    { T: TB, auto: autoB, bpm: 87, name: '174 track, bpm 87 (/2)' },
    { T: TD, auto: autoD, bpm: 256, name: '128 track, bpm 256 (x2)' }
  ];
  cases.forEach(function (c) {
    var dur = c.T.x.length / SR;
    var a = core.analyze(c.T.x, SR, { bpm: c.bpm });
    check(Math.abs(a.bpm - c.bpm) / c.bpm <= 0.005, c.name + ': analysis.bpm ' + a.bpm + ' within 0.5%');
    check(a.bpmAuto === c.auto.bpm, c.name + ': bpmAuto ' + a.bpmAuto + ' === auto bpm ' + c.auto.bpm);
    var ph = gridPhaseMs(a, c.T);
    check(Math.abs(ph) < 15, c.name + ': grid on true beats (' + ph.toFixed(1) + 'ms)');
    check(a.offset >= 0 && a.offset < 60 / a.bpm + 1e-6, c.name + ': offset in [0, beat)');
    check(a.previewStart >= 0 && a.previewStart <= Math.max(0, dur - 15) + 0.01, c.name + ': previewStart range');
    chartsValid(a, dur, c.name);
    var lp = DIFFS.map(function (d) { return patternStats(a.charts[d].notes); });
    check(lp.every(function (q) { return q.leftPct >= 44 && q.leftPct <= 56; }), c.name + ': left-hand share in 44..56 (' + lp.map(function (q) { return q.leftPct.toFixed(1); }).join('/') + ')');
    check(lp[2].maxSingleRun <= 3 && lp[3].maxSingleRun <= 3, c.name + ': hard/expert same-hand single run <= 3 (' + lp[2].maxSingleRun + '/' + lp[3].maxSingleRun + ')');
    var a2 = core.analyze(c.T.x, SR, { bpm: c.bpm });
    check(JSON.stringify(a) === JSON.stringify(a2), c.name + ': deterministic');
    check(JSON.stringify(a.charts) !== JSON.stringify(c.auto.charts), c.name + ': charts follow the new grid (differ from auto)');
  });

  // rounded / slightly wrong requests are refined towards the true tempo (period may move <= 0.5 %)
  [[TA, 120.03, 120], [TA, 119.5, 120], [TB, 174.5, 174], [TD, 128.03, 128], [TD, 127.5, 128]].forEach(function (c) {
    var a = core.analyze(c[0].x, SR, { bpm: c[1] });
    check(Math.abs(a.bpm - c[1]) / c[1] <= 0.005 + 1e-9, 'request ' + c[1] + ': bpm ' + a.bpm + ' within 0.5% of request');
    check(Math.abs(a.bpm - c[2]) < 0.1, 'request ' + c[1] + ': refined to true ' + c[2] + ' within 0.1 BPM (' + a.bpm + ')');
    var ph = gridPhaseMs(a, c[0]);
    check(Math.abs(ph) < 15, 'request ' + c[1] + ': phase error ' + ph.toFixed(1) + 'ms');
  });

  // range boundaries 40 and 300 are accepted
  [40, 300].forEach(function (b) {
    var a = core.analyze(TA.x, SR, { bpm: b });
    check(Math.abs(a.bpm - b) / b <= 0.005, 'boundary bpm ' + b + ' accepted (' + a.bpm + ')');
    chartsValid(a, TA.x.length / SR, 'boundary bpm ' + b);
  });

  // invalid values are ignored: identical output to no override
  [0, -5, 1000, NaN, 'abc', null, undefined, Infinity, 39.99, 300.01, '128'].forEach(function (v) {
    var j = JSON.stringify(core.analyze(TA.x, SR, { bpm: v }));
    check(j === autoJA, 'invalid bpm ' + String(typeof v === 'string' ? "'" + v + "'" : v) + ' ignored (identical to auto)');
  });

  // worker-source factory and analyzeIter stepping honour the override identically
  var ref = JSON.stringify(core.analyze(TB.x, SR, { bpm: 87 }));
  var fresh = new Function('return ' + core.__source() + ';')();
  check(JSON.stringify(fresh.analyze(TB.x, SR, { bpm: 87 })) === ref, 'override: factory source re-evaluated gives identical result');
  var it = core.analyzeIter(TB.x, SR, { bpm: 87 }), r;
  while (!(r = it.next()).done) { /* step */ }
  check(JSON.stringify(r.value) === ref, 'override: analyzeIter stepping identical');

  // silent input: no tempo to refine, the request is returned as is
  var sil = core.analyze(new Float32Array(SR * 10), SR, { bpm: 133 });
  check(sil.bpm === 133 && sil.bpmAuto === 120, 'silence with override: bpm ' + sil.bpm + ', bpmAuto ' + sil.bpmAuto);
})();

// ---------------------------------------------------------------- robustness
(function () {
  console.log('Robustness');
  var cases = {
    silence: new Float32Array(SR * 20),
    tiny: new Float32Array(SR * 1).map(function (v, i) { return Math.sin(i * 0.1) * 0.5; }),
    noise: (function () { var r = S.rngFactory(9), x = new Float32Array(SR * 30); for (var i = 0; i < x.length; i++) x[i] = (r() - 0.5) * 0.3; return x; })()
  };
  Object.keys(cases).forEach(function (k) {
    var res, err = null;
    try { res = core.analyze(cases[k], SR); } catch (e) { err = e; }
    check(!err, 'robust: ' + k + ' does not throw ' + (err ? err.stack : ''));
    if (res) {
      var dur = cases[k].length / SR;
      DIFFS.forEach(function (d) {
        var e = validate(res.charts[d], dur);
        check(e.length === 0, 'robust: ' + k + ' ' + d + ' valid (' + e.slice(0, 2).join(';') + ')');
      });
      check(isFinite(res.bpm) && isFinite(res.offset) && isFinite(res.previewStart), 'robust: ' + k + ' finite fields');
    }
  });
  // 48 kHz input goes through the internal resampler and still finds the tempo
  var T = S.trackA(48000, 40, 3);
  var r48 = core.analyze(T.x, 48000);
  check(Math.abs(r48.bpm - 120) / 120 < 0.02, '48 kHz input: BPM ' + r48.bpm);
})();

// ---------------------------------------------------------------- runtime
var runtime = {};
(function () {
  console.log('Runtime (4-minute signal)');
  var T = S.trackA(SR, 240, 77);
  var t0 = Date.now();
  var r = core.analyze(T.x, SR);
  runtime.ms22 = Date.now() - t0;
  check(runtime.ms22 < 8000, '4-min analysis at 22.05 kHz: ' + runtime.ms22 + 'ms < 8000ms');
  check(Math.abs(r.bpm - 120) / 120 < 0.02, '4-min BPM ' + r.bpm);
  var T44 = S.trackA(44100, 240, 77);
  t0 = Date.now();
  core.analyze(T44.x, 44100);
  runtime.ms44 = Date.now() - t0;
  check(runtime.ms44 < 8000, '4-min analysis at 44.1 kHz (incl. resample): ' + runtime.ms44 + 'ms < 8000ms');
})();

// ---------------------------------------------------------------- summary
console.log('\n' + pad('track', 23) + pad('diff', 7) + lpad('bpm', 8) + lpad('phase', 7) + lpad('notes', 6) + lpad('nps', 6) +
  lpad('lim', 4) + lpad('med', 6) + lpad('p90', 6) + lpad('hold%', 6) + lpad('flk%', 6) + lpad('chd%', 6) + lpad('lvl', 4) +
  lpad('L%', 6) + lpad('rep%', 5) + lpad('fsh%', 5) + lpad('run', 4) + lpad('srun', 5) + lpad('viol', 5) + lpad('ms', 6));
rows.forEach(function (r) {
  console.log(pad(r.track, 23) + pad(r.diff, 7) + lpad(r.bpm.toFixed(2), 8) + lpad(r.ph.toFixed(1), 7) + lpad(r.n, 6) +
    lpad(r.dens.toFixed(2), 6) + lpad(r.lim ? 'y' : '-', 4) + lpad(r.med.toFixed(1), 6) + lpad(r.p90.toFixed(1), 6) +
    lpad(r.hold.toFixed(1), 6) + lpad(r.flick.toFixed(1), 6) + lpad(r.chord.toFixed(1), 6) + lpad(r.level, 4) +
    lpad(r.ps.leftPct.toFixed(1), 6) + lpad(r.ps.repPct.toFixed(0), 5) + lpad(r.ps.fastSamePct.toFixed(0), 5) +
    lpad(r.ps.maxFastRun, 4) + lpad(r.ps.maxSingleRun, 5) + lpad(r.viol, 5) + lpad(r.ms, 6));
});
console.log('\ncolumns: phase=beat phase error (ms), med/p90=|note - nearest true onset| (ms), lim=onset-limited density,');
console.log('L%=left-hand share, rep%=consecutive same-lane, fsh%=same-hand share of fast (<0.2s) transitions, run=longest fast same-hand run,');
console.log('srun=longest same-hand run of single notes (chords end it, notes forced by an other-hand hold exempt)');
console.log('runtime 4-min: ' + runtime.ms22 + ' ms @22.05k, ' + runtime.ms44 + ' ms @44.1k (incl. resample)');
console.log('\n' + (checks - failures.length) + '/' + checks + ' checks passed');
if (failures.length) { console.log('FAILED:\n  ' + failures.join('\n  ')); process.exit(1); }
console.log('ALL PASS');
