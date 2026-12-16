// PRISMA BEAT — ENGINE 테스트 (Playwright)
// 실행: node test/engine-test.js   (스크린샷: test/engine-shots/*.png)
'use strict';
var path = require('path');
var fs = require('fs');
var http = require('http');
var pw;
try { pw = require('playwright'); } catch (e) {
  var gp = require('child_process').execSync('npm root -g').toString().trim();
  pw = require(path.join(gp, 'playwright'));
}

var ROOT = path.resolve(__dirname, '..');
var SHOTS = path.join(__dirname, 'engine-shots');
var TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css' };

function serve() {
  return new Promise(function (resolve) {
    var srv = http.createServer(function (req, res) {
      var p = path.join(ROOT, decodeURIComponent(req.url.split('?')[0]));
      if (p.indexOf(ROOT) !== 0) { res.writeHead(403); return res.end(); }
      fs.readFile(p, function (err, data) {
        if (err) { res.writeHead(404); return res.end('not found'); }
        res.writeHead(200, { 'Content-Type': TYPES[path.extname(p)] || 'application/octet-stream' });
        res.end(data);
      });
    });
    srv.listen(0, '127.0.0.1', function () { resolve(srv); });
  });
}

var results = [];
function check(name, cond, detail) {
  results.push({ name: name, ok: !!cond });
  console.log((cond ? '  PASS ' : '  FAIL ') + name + (detail ? '  — ' + detail : ''));
}

function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

var TAP = ['KeyS', 'KeyD', 'KeyF', 'KeyJ', 'KeyK', 'KeyL'];
var FLK = ['KeyW', 'KeyE', 'KeyR', 'KeyU', 'KeyI', 'KeyO'];
function press(list, code, t, up) { list.push({ t: t, code: code, type: 'down' }); list.push({ t: up, code: code, type: 'up' }); }

// 판정 시나리오 스크립트 (harness 채보 기준)
function scriptA() {
  var a = [];
  press(a, TAP[0], 2.0, 2.05);            // 0 PERFECT
  press(a, TAP[1], 2.568, 2.62);          // 1 GREAT (late)
  press(a, TAP[2], 2.89, 2.95);           // 2 GOOD (early)
  /* 3: no press → MISS */
  press(a, TAP[4], 4.0, 4.04);            // 4 flick by tap key → ignored
  press(a, FLK[4], 4.02, 4.06);           //   then flick key → PERFECT
  press(a, TAP[5], 4.5, 4.55);            // 5 flick by tap key only → MISS (easyFlick → PERFECT)
  press(a, TAP[0], 5.0, 6.1);             // 6 hold kept → P + tail P
  press(a, TAP[5], 5.0, 5.05);            // 7 double → P
  press(a, TAP[2], 6.5, 7.0);             // 8 hold released early → P + tail MISS
  press(a, TAP[3], 6.5, 7.4);             // 9 hold released within last 150ms → P + tail P
  press(a, TAP[1], 8.0, 8.05);            // 10
  press(a, TAP[4], 8.0, 8.05);            // 11
  /* 12: hold no press → MISS + MISS */
  press(a, FLK[2], 9.5, 9.55);            // 13 flick
  press(a, FLK[3], 9.5, 9.55);            // 14 flick
  press(a, TAP[0], 9.8, 9.85);            // 15 too early → no effect
  press(a, TAP[0], 9.97, 10.02);          //    → PERFECT
  press(a, TAP[0], 10.56, 10.6);          // 16 earliest note only → GREAT (late)
  press(a, TAP[0], 10.65, 10.7);          // 17 PERFECT
  press(a, TAP[2], 11.2, 11.85);          // 18 hold kept → P + P
  return a;
}

// 모든 노트를 정확히 치는 스크립트
function scriptPerfect(chart) {
  var a = [];
  chart.notes.forEach(function (n) {
    var code = n.type === 'flick' ? FLK[n.lane] : TAP[n.lane];
    if (n.type === 'hold') press(a, code, n.t, n.t + n.dur + 0.03);
    else press(a, code, n.t, n.t + 0.04);
  });
  return a;
}

function expectedScore(c, maxCombo, total) {
  var w = c.perfect + 0.7 * c.great + 0.4 * c.good;
  return Math.round(1e6 * (0.9 * w / total + 0.1 * maxCombo / total));
}

async function waitFinish(page, timeoutMs) {
  await page.waitForFunction(function () { return window.H.result !== null; }, null, { timeout: timeoutMs || 40000, polling: 100 });
  await sleep(400);
  return page.evaluate(function () { return { r: window.H.result, n: window.H.finishCount, d: window.H.game._debug() }; });
}

async function waitSong(page, t) {
  await page.waitForFunction(function (tt) { return window.H.game && window.H.game.songTime() >= tt; }, t, { timeout: 30000, polling: 16 });
}

(async function main() {
  if (!fs.existsSync(SHOTS)) fs.mkdirSync(SHOTS);
  var srv = await serve();
  var url = 'http://127.0.0.1:' + srv.address().port + '/test/engine-harness.html';
  var browser = await pw.chromium.launch();
  var context = await browser.newContext({ viewport: { width: 1280, height: 720 }, deviceScaleFactor: 1 });
  var page = await context.newPage();
  var errors = [];
  page.on('console', function (m) { if (m.type() === 'error') errors.push(m.text()); });
  page.on('pageerror', function (e) { errors.push(String(e)); });

  await page.goto(url);
  await page.click('#go');
  await page.waitForFunction(function () { return window.H && window.H.ready; });
  var chart = await page.evaluate(function () { return window.H.chart; });
  var t0 = Date.now();

  // ---------- (1) autoplay ----------
  console.log('\n[1] autoplay');
  await page.evaluate(function () { window.H.run({ autoplay: true }); });
  await waitSong(page, 2.02);
  await page.screenshot({ path: path.join(SHOTS, 'auto-01-first.png') });
  await waitSong(page, 4.03);
  await page.screenshot({ path: path.join(SHOTS, 'auto-02-flick.png') });
  await waitSong(page, 5.5);
  await page.screenshot({ path: path.join(SHOTS, 'auto-03-hold.png') });
  await waitSong(page, 9.52);
  await page.screenshot({ path: path.join(SHOTS, 'auto-04-dflick.png') });
  await waitSong(page, 12.3);
  await page.screenshot({ path: path.join(SHOTS, 'auto-05-clear.png') });
  var A = await waitFinish(page);
  console.log('   result:', JSON.stringify(A.r));
  check('autoplay: all PERFECT', A.r.counts.perfect === A.r.totalNotes && A.r.totalNotes === 24, JSON.stringify(A.r.counts));
  check('autoplay: score 1000000', A.r.score === 1000000, A.r.score);
  check('autoplay: rank SS', A.r.rank === 'SS');
  check('autoplay: fullCombo & allPerfect', A.r.fullCombo && A.r.allPerfect);
  check('autoplay: maxCombo == total', A.r.maxCombo === 24);
  check('onFinish called once', A.n === 1);
  check('state finished', A.d.state === 'finished');

  // ---------- (2) scripted judgements ----------
  console.log('\n[2] scripted input (easyFlick=false)');
  await page.evaluate(function (s) { window.H.run({}); window.H.schedule(s); }, scriptA());
  await waitSong(page, 5.4);
  await page.screenshot({ path: path.join(SHOTS, 'play-01-hold.png') });
  await waitSong(page, 7.1);
  await page.screenshot({ path: path.join(SHOTS, 'play-02-holdbreak.png') });
  var B = await waitFinish(page);
  var heads = B.d.notes.map(function (n) { return n.head; });
  var tails = B.d.notes.map(function (n) { return n.tail; });
  console.log('   heads:', heads.join(','));
  console.log('   tails:', tails.join(','));
  console.log('   result:', JSON.stringify(B.r));
  var expHeads = ['perfect', 'great', 'good', 'miss', 'perfect', 'miss', 'perfect', 'perfect', 'perfect', 'perfect',
    'perfect', 'perfect', 'miss', 'perfect', 'perfect', 'perfect', 'great', 'perfect', 'perfect'];
  var expTails = [null, null, null, null, null, null, 'perfect', null, 'miss', 'perfect', null, null, 'miss', null, null, null, null, null, 'perfect'];
  var labels = ['tap perfect', 'tap great late', 'tap good early', 'no press miss', 'flick: tap key ignored then flick key',
    'flick w/ tap key → miss', 'hold head', 'double tap', 'hold(early release) head', 'hold(late-window release) head',
    'double a', 'double b', 'unpressed hold head', 'double flick a', 'double flick b', 'early-outside-window not consumed',
    'one key → earliest note', 'next note', 'last hold head'];
  for (var i = 0; i < expHeads.length; i++) check('note ' + i + ' ' + labels[i], heads[i] === expHeads[i], heads[i]);
  check('hold kept → tail PERFECT', tails[6] === 'perfect');
  check('hold released early → tail MISS', tails[8] === 'miss');
  check('hold released in last 150ms → tail PERFECT', tails[9] === 'perfect');
  check('hold head miss → tail MISS', tails[12] === 'miss');
  check('counts', B.r.counts.perfect === 16 && B.r.counts.great === 2 && B.r.counts.good === 1 && B.r.counts.miss === 5, JSON.stringify(B.r.counts));
  check('early/late', B.r.early === 1 && B.r.late === 2, B.r.early + '/' + B.r.late);
  check('maxCombo 7', B.r.maxCombo === 7, B.r.maxCombo);
  check('score formula', B.r.score === expectedScore(B.r.counts, B.r.maxCombo, 24), B.r.score + ' vs ' + expectedScore(B.r.counts, B.r.maxCombo, 24));
  check('rank D for ' + B.r.score, B.r.rank === 'D');
  check('accuracy', Math.abs(B.r.accuracy - 100 * (16 + 1.4 + 0.4) / 24) < 0.01, B.r.accuracy);

  console.log('\n[2b] scripted input (easyFlick=true)');
  await page.evaluate(function (s) { window.H.run({ easyFlick: true }); window.H.schedule(s); }, scriptA());
  var C = await waitFinish(page);
  var cheads = C.d.notes.map(function (n) { return n.head; });
  check('easyFlick: flick hit by tap key (note 4)', cheads[4] === 'perfect');
  check('easyFlick: flick hit by tap key (note 5)', cheads[5] === 'perfect');
  check('easyFlick counts', C.r.counts.perfect === 17 && C.r.counts.miss === 4, JSON.stringify(C.r.counts));

  console.log('\n[2c] pointer input (mouse tap + swipe-up flick)');
  await page.evaluate(function () { window.H.run({}); });
  var lp0 = await page.evaluate(function () { return window.H.game.renderer.lanePoint(0); });
  var lp4 = await page.evaluate(function () { return window.H.game.renderer.lanePoint(4); });
  await waitSong(page, 1.995);
  await page.mouse.move(lp0.x, lp0.y); await page.mouse.down(); await page.mouse.up();
  await waitSong(page, 3.99);
  await page.mouse.move(lp4.x, lp4.y); await page.mouse.down();
  await page.mouse.move(lp4.x, lp4.y - 25, { steps: 2 }); await page.mouse.move(lp4.x, lp4.y - 60, { steps: 2 });
  await page.mouse.up();
  await waitSong(page, 4.3);
  var P = await page.evaluate(function () { return window.H.game._debug(); });
  check('pointer tap hits tap note', P.notes[0].head && P.notes[0].head !== 'miss', P.notes[0].head);
  check('pointer swipe-up hits flick note', P.notes[4].head && P.notes[4].head !== 'miss', P.notes[4].head);

  // ---------- (3) no input ----------
  console.log('\n[3] no input');
  await page.evaluate(function () { window.H.run({}); });
  await waitSong(page, 3.62);
  await page.screenshot({ path: path.join(SHOTS, 'miss-01.png') });
  var D = await waitFinish(page);
  check('no input: all MISS', D.r.counts.miss === 24 && D.r.counts.perfect === 0, JSON.stringify(D.r.counts));
  check('no input: score 0 / rank D / combo 0', D.r.score === 0 && D.r.rank === 'D' && D.r.maxCombo === 0);
  check('no input: not fullCombo', !D.r.fullCombo && !D.r.allPerfect);

  // ---------- (4) pause / resume ----------
  console.log('\n[4] pause/resume (perfect script, real Escape key)');
  await page.evaluate(function (s) { window.H.run({}); window.H.schedule(s); window.H.monitor(); }, scriptPerfect(chart));
  await waitSong(page, 5.3);  // lane0 hold in progress
  await page.keyboard.press('Escape');
  await sleep(100);
  var p1 = await page.evaluate(function () { return window.H.game._debug(); });
  await page.screenshot({ path: path.join(SHOTS, 'pause-01.png') });
  await sleep(700);
  var p2 = await page.evaluate(function () { return window.H.game._debug(); });
  check('paused state', p1.state === 'paused' && p2.state === 'paused', p1.state);
  check('songTime frozen while paused', Math.abs(p1.songTime - p2.songTime) < 1e-9, p1.songTime + ' / ' + p2.songTime);
  check('onPauseChange(true)', JSON.stringify(await page.evaluate(function () { return window.H.pauseLog; })) === '[true]');
  var pausedAt = p1.songTime;
  await page.keyboard.press('Escape');
  await sleep(1300);
  var p3 = await page.evaluate(function () { return window.H.game._debug(); });
  await page.screenshot({ path: path.join(SHOTS, 'pause-02-countdown.png') });
  check('countdown state after resume', p3.state === 'countdown', p3.state);
  check('songTime held during countdown', Math.abs(p3.songTime - pausedAt) < 1e-6, p3.songTime);
  check('onPauseChange(false)', JSON.stringify(await page.evaluate(function () { return window.H.pauseLog; })) === '[true,false]');
  await page.waitForFunction(function () { return window.H.game.state === 'playing'; }, null, { timeout: 5000, polling: 16 });
  var p4 = await page.evaluate(function () { return window.H.game._debug(); });
  check('resumes from paused song time', p4.songTime - pausedAt >= -0.001 && p4.songTime - pausedAt < 0.1, (p4.songTime - pausedAt).toFixed(4));
  var E = await waitFinish(page);
  console.log('   result:', JSON.stringify(E.r));
  check('pause/resume: all PERFECT with exact input (incl. hold across pause)', E.r.counts.perfect === 24, JSON.stringify(E.r.counts));
  var sync = await page.evaluate(function () {
    var ct = window.H.clickTimes;
    return window.H.clicks.map(function (c) {
      var best = 1e9;
      ct.forEach(function (t) { if (Math.abs(c.pos - t) < Math.abs(best)) best = c.pos - t; });
      return { pos: c.pos, err: best };
    });
  });
  var before = sync.filter(function (s) { return s.pos < pausedAt; });
  var after = sync.filter(function (s) { return s.pos > pausedAt; });
  function mean(a) { return a.reduce(function (x, y) { return x + y.err; }, 0) / Math.max(1, a.length); }
  console.log('   audio onset error before pause (ms):', before.map(function (s) { return (s.err * 1000).toFixed(1); }).join(' '));
  console.log('   audio onset error after resume (ms):', after.map(function (s) { return (s.err * 1000).toFixed(1); }).join(' '));
  check('audio clicks detected before & after pause', before.length >= 4 && after.length >= 6, before.length + '/' + after.length);
  check('audio position matches game clock (|err| < 25ms)', sync.every(function (s) { return Math.abs(s.err) < 0.025; }));
  check('sync unchanged across pause (Δmean < 10ms)', Math.abs(mean(before) - mean(after)) < 0.010, ((mean(after) - mean(before)) * 1000).toFixed(2) + 'ms');

  // ---------- (4b) destroy ----------
  await page.evaluate(function () { window.H.run({}); });
  await waitSong(page, 0.5);
  await page.evaluate(function () { window.H.game.destroy(); });
  var dd = await page.evaluate(function () { return window.H.game._debug().state; });
  check('destroy()', dd === 'destroyed');

  // ---------- (5) console errors ----------
  console.log('\n[5] console');
  check('no console errors', errors.length === 0, errors.join(' | '));

  // ---------- extra screenshots: DPR 2 + small window ----------
  var ctx2 = await browser.newContext({ viewport: { width: 960, height: 600 }, deviceScaleFactor: 2 });
  var pg2 = await ctx2.newPage();
  pg2.on('pageerror', function (e) { errors.push(String(e)); });
  await pg2.goto(url);
  await pg2.click('#go');
  await pg2.waitForFunction(function () { return window.H && window.H.ready; });
  await pg2.evaluate(function () { window.H.run({ autoplay: true, noteSpeed: 6, bgDim: 0.2 }); });
  await waitSong(pg2, 6.52);
  await pg2.screenshot({ path: path.join(SHOTS, 'dpr2-960x600.png') });
  await pg2.setViewportSize({ width: 1600, height: 700 });
  await sleep(300);
  await pg2.screenshot({ path: path.join(SHOTS, 'dpr2-resized.png') });
  check('no errors in DPR2/resize run', errors.length === 0, errors.join(' | '));
  await ctx2.close();

  await browser.close();
  srv.close();
  var failed = results.filter(function (r) { return !r.ok; });
  console.log('\n' + (results.length - failed.length) + '/' + results.length + ' passed in ' + ((Date.now() - t0) / 1000).toFixed(1) + 's');
  process.exit(failed.length ? 1 : 0);
})().catch(function (e) { console.error(e); process.exit(2); });
