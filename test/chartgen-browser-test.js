'use strict';
/*
 * PRISMA BEAT — chartgen browser test (Playwright, Chromium).
 * Loads js/chartgen-core.js + js/chartgen.js in a page (both as <script src> over
 * file:// and inlined into one HTML like the single-file build), renders a test
 * song with OfflineAudioContext, and checks PB.ChartGen.generate on the Worker
 * path and on the main-thread fallback path (Worker missing / Worker throwing).
 * Run: node test/chartgen-browser-test.js
 */
var fs = require('fs');
var os = require('os');
var path = require('path');
var playwright = require('playwright');

var ROOT = path.join(__dirname, '..');
var CORE = path.join(ROOT, 'js', 'chartgen-core.js');
var GEN = path.join(ROOT, 'js', 'chartgen.js');

var failures = [], checks = 0;
function check(cond, msg) {
  checks++;
  console.log((cond ? '  ok   ' : '  FAIL ') + msg);
  if (!cond) failures.push(msg);
}

// In-page: render a 120 BPM, 44.1 kHz stereo test song with OfflineAudioContext.
function renderSong() {
  var sr = 44100, dur = 40, bpm = 120, beat = 60 / bpm, t0 = 0.6;
  var ctx = new OfflineAudioContext(2, sr * dur, sr);
  var noise = ctx.createBuffer(1, sr, sr);
  var nd = noise.getChannelData(0), seed = 12345;
  for (var i = 0; i < nd.length; i++) { seed = (seed * 1103515245 + 12345) & 0x7fffffff; nd[i] = seed / 0x3fffffff - 1; }
  var hp = ctx.createBiquadFilter(); hp.type = 'highpass'; hp.frequency.value = 6000; hp.connect(ctx.destination);
  function kick(t) {
    var o = ctx.createOscillator(), g = ctx.createGain();
    o.frequency.setValueAtTime(150, t); o.frequency.exponentialRampToValueAtTime(48, t + 0.08);
    g.gain.setValueAtTime(0.9, t); g.gain.exponentialRampToValueAtTime(0.001, t + 0.4);
    o.connect(g); g.connect(ctx.destination); o.start(t); o.stop(t + 0.45);
  }
  function hat(t, a) {
    var s = ctx.createBufferSource(), g = ctx.createGain();
    s.buffer = noise; g.gain.setValueAtTime(a, t); g.gain.exponentialRampToValueAtTime(0.001, t + 0.06);
    s.connect(g); g.connect(hp); s.start(t, (t * 7.31) % 0.5, 0.08);
  }
  function snare(t) {
    var s = ctx.createBufferSource(), g = ctx.createGain();
    s.buffer = noise; g.gain.setValueAtTime(0.5, t); g.gain.exponentialRampToValueAtTime(0.001, t + 0.2);
    s.connect(g); g.connect(ctx.destination); s.start(t, 0.1, 0.25);
  }
  function tone(t, f, len) {
    var o = ctx.createOscillator(), g = ctx.createGain();
    o.type = 'triangle'; o.frequency.value = f;
    g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(0.3, t + 0.01);
    g.gain.setValueAtTime(0.25, t + len); g.gain.linearRampToValueAtTime(0, t + len + 0.05);
    o.connect(g); g.connect(ctx.destination); o.start(t); o.stop(t + len + 0.06);
  }
  var notes = [330, 392, 440, 494, 587, 659];
  for (var b = 0; t0 + (b + 1) * 4 * beat < dur - 1; b++) {
    for (var k = 0; k < 4; k++) {
      var t = t0 + (4 * b + k) * beat;
      if (k % 2 === 0) kick(t); else snare(t);
      hat(t, 0.3); hat(t + beat / 2, 0.2);
      if (b % 4 === 3 && k === 2) tone(t, notes[b % 6], 2 * beat * 0.9);
      else if (!(b % 4 === 3 && k === 3)) tone(t, notes[(b * 4 + k) % 6], beat * 0.4);
    }
  }
  return ctx.startRendering();
}

// In-page: run generate and collect diagnostics.
function runGenerate(mode, bpm) {
  if (mode === 'noWorker') { window.Worker = undefined; }
  if (mode === 'throwingWorker') { window.Worker = function () { throw new Error('blocked'); }; }
  return renderSong().then(function (buf) {
    var prog = [], ticks = [], last = performance.now(), maxGap = 0;
    var iv = setInterval(function () { var n = performance.now(); maxGap = Math.max(maxGap, n - last); last = n; ticks.push(n); }, 10);
    var t0 = performance.now();
    var opts = { onProgress: function (p, l) { prog.push([p, l]); } };
    if (bpm !== undefined) opts.bpm = bpm;
    return PB.ChartGen.generate(buf, opts).then(function (a) {
      clearInterval(iv);
      var errs = {};
      ['easy', 'normal', 'hard', 'expert'].forEach(function (d) { errs[d] = PB.ChartGenCore.validateChart(a.charts[d], a.duration); });
      return {
        analysis: a, json: JSON.stringify(a), path: PB.ChartGen.lastPath, ms: performance.now() - t0,
        prog: prog, maxGap: maxGap, errs: errs, bufDuration: buf.duration, sr: buf.sampleRate, ch: buf.numberOfChannels
      };
    });
  });
}

function makePages() {
  var dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pb-chartgen-'));
  var head = '<!doctype html><meta charset="utf-8"><title>chartgen test</title>' +
    '<script>window.__k0 = Object.keys(window);</script>';
  var srcPage = path.join(dir, 'src.html');
  fs.writeFileSync(srcPage, head +
    '<script src="' + 'file://' + CORE + '"></script><script src="' + 'file://' + GEN + '"></script>');
  // single-file build style: scripts inlined (reverse load order is allowed: modules resolve at call time)
  var inlinePage = path.join(dir, 'inline.html');
  fs.writeFileSync(inlinePage, head +
    '<script>\n' + fs.readFileSync(GEN, 'utf8') + '\n</script>\n' +
    '<script>\n' + fs.readFileSync(CORE, 'utf8') + '\n</script>');
  return { dir: dir, src: srcPage, inline: inlinePage };
}

(async function main() {
  var pages = makePages();
  var browser = await playwright.chromium.launch();
  var results = {};
  try {
    var runs = [
      ['src', 'worker'], ['src', 'noWorker'], ['src', 'throwingWorker'],
      ['inline', 'worker'], ['inline', 'noWorker'],
      ['src', 'worker', 240], ['src', 'noWorker', 240]   // manual BPM override on both paths
    ];
    for (var i = 0; i < runs.length; i++) {
      var pageKind = runs[i][0], mode = runs[i][1], reqBpm = runs[i][2];
      var label = pageKind + '/' + mode + (reqBpm ? '/bpm' + reqBpm : '');
      console.log('\n[' + label + ']');
      var page = await browser.newPage();
      var consoleErrors = [];
      page.on('pageerror', function (e) { consoleErrors.push(String(e)); });
      await page.goto('file://' + pages[pageKind]);
      var globals = await page.evaluate(function () {
        return Object.keys(window).filter(function (k) { return window.__k0.indexOf(k) < 0 && k !== '__k0'; });
      });
      check(globals.length === 1 && globals[0] === 'PB', label + ': only global added is PB (' + globals.join(',') + ')');
      var hasApi = await page.evaluate(function () {
        return !!(window.PB && PB.ChartGen && PB.ChartGen.generate && PB.ChartGenCore && PB.ChartGenCore.analyze);
      });
      check(hasApi, label + ': PB.ChartGen / PB.ChartGenCore exposed');
      var r = await page.evaluate('(function () {\n' + renderSong.toString() + '\n' + runGenerate.toString() +
        '\nreturn runGenerate(' + JSON.stringify(mode) + ', ' + JSON.stringify(reqBpm) + ');\n})()')
        .catch(function (e) { return { error: String(e) }; });
      if (r.error) { check(false, label + ': generate threw ' + r.error); await page.close(); continue; }
      results[label] = r;
      var a = r.analysis;
      var wantPath = mode === 'worker' ? 'worker' : 'main';
      check(r.path === wantPath, label + ': execution path ' + r.path + ' (expected ' + wantPath + ')');
      if (reqBpm) {
        check(Math.abs(a.bpm - reqBpm) / reqBpm <= 0.005, label + ': overridden bpm ' + a.bpm + ' within 0.5% of ' + reqBpm);
        check(Math.abs(a.bpmAuto - 120) / 120 < 0.02, label + ': bpmAuto ' + a.bpmAuto + ' (auto-detected)');
      } else {
        check(Math.abs(a.bpm - 120) / 120 < 0.02, label + ': bpm ' + a.bpm);
        check(a.bpmAuto === a.bpm, label + ': bpmAuto === bpm (' + a.bpmAuto + ')');
      }
      var P = reqBpm ? 60 / reqBpm : 0.5, ph = ((a.offset - 0.6) % P + P * 1.5) % P - P / 2;
      check(Math.abs(ph) < 0.02, label + ': beat phase error ' + (ph * 1000).toFixed(1) + 'ms');
      check(Math.abs(a.duration - r.bufDuration) < 1e-6, label + ': duration ' + a.duration.toFixed(3));
      var counts = ['easy', 'normal', 'hard', 'expert'].map(function (d) { return a.charts[d].notes.length; });
      check(counts[0] > 20 && counts[0] < counts[1] && counts[1] < counts[2] && counts[2] <= counts[3], label + ': note counts ' + counts.join('/'));
      var nErr = Object.keys(r.errs).reduce(function (s, d) { return s + r.errs[d].length; }, 0);
      check(nErr === 0, label + ': all charts pass validateChart');
      var mono = r.prog.every(function (p, k) { return k === 0 || p[0] >= r.prog[k - 1][0]; });
      check(mono && r.prog.length >= 5 && r.prog[r.prog.length - 1][0] === 1, label + ': progress monotonic 0..1 (' + r.prog.length + ' events)');
      check(r.prog.every(function (p) { return /[가-힣]/.test(p[1]); }), label + ': Korean stage labels (' + Array.from(new Set(r.prog.map(function (p) { return p[1]; }))).slice(0, 4).join(', ') + ' ...)');
      if (mode !== 'worker') check(r.maxGap < 250, label + ': main thread stays responsive (max timer gap ' + r.maxGap.toFixed(0) + 'ms)');
      else check(r.maxGap < 150, label + ': UI unblocked during worker analysis (max timer gap ' + r.maxGap.toFixed(0) + 'ms)');
      check(consoleErrors.length === 0, label + ': no page errors ' + consoleErrors.join(' | '));
      console.log('       analysis time ' + r.ms.toFixed(0) + 'ms, input ' + r.ch + 'ch @' + r.sr + 'Hz');
      await page.close();
    }
    // worker and fallback paths must produce identical analyses
    var ref = results['src/worker'] && results['src/worker'].json;
    Object.keys(results).forEach(function (k) {
      if (k !== 'src/worker' && !/\/bpm/.test(k)) check(results[k].json === ref, k + ': identical result to src/worker');
    });
    var ovW = results['src/worker/bpm240'], ovM = results['src/noWorker/bpm240'];
    check(!!(ovW && ovM && ovW.json === ovM.json), 'bpm override: worker and fallback paths give identical results');
    check(!!(ovW && ovW.json !== ref), 'bpm override: result differs from auto-detected analysis');
  } finally {
    await browser.close();
    try { fs.rmSync(pages.dir, { recursive: true, force: true }); } catch (e) { /* ignore */ }
  }
  console.log('\n' + (checks - failures.length) + '/' + checks + ' checks passed');
  if (failures.length) { console.log('FAILED:\n  ' + failures.join('\n  ')); process.exit(1); }
  console.log('ALL PASS');
})().catch(function (e) { console.error(e); process.exit(1); });
