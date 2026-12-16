/* PRISMA BEAT — SHELL end-to-end test (Playwright)
 *
 *   node test/shell-test.js          → runs against test/stubs (generates test/shell-test.html from index.html)
 *   node test/shell-test.js --real   → runs against index.html with the real ENGINE/CHARTGEN files
 *
 * Screenshots are written to test/shell-shots/<mode>/.
 */
'use strict';
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');

const ROOT = path.resolve(__dirname, '..');
const REAL = process.argv.includes('--real');      // everything real (needs js/chartgen.js)
const ENGINE = process.argv.includes('--engine');  // real ENGINE files, stubbed CHARTGEN
const MODE = REAL ? 'real' : ENGINE ? 'engine' : 'stub';
const STUB = !REAL && !ENGINE;               // stub game/audio hooks (__pbLog, PB.Game._last) available
const SHOTS = path.join(__dirname, 'shell-shots', MODE);
fs.mkdirSync(SHOTS, { recursive: true });

// ---------- build the stubbed test page from index.html ----------
function makeStubPage() {
  let html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const stubbed = ENGINE ? ['chartgen-core', 'chartgen'] : ['audio', 'input', 'render', 'game', 'chartgen-core', 'chartgen'];
  html = html.replace(/href="css\//g, 'href="../css/');
  html = html.replace(/<script src="js\/([\w-]+)\.js"><\/script>/g, (m, name) =>
    stubbed.includes(name) ? `<script src="stubs/${name}.js"></script>` : `<script src="../js/${name}.js"></script>`);
  const out = path.join(__dirname, ENGINE ? 'shell-test-engine.html' : 'shell-test.html');
  fs.writeFileSync(out, html);
  return out;
}
const PAGE = REAL ? path.join(ROOT, 'index.html') : makeStubPage();
const URL = 'file://' + PAGE;

// ---------- synthetic WAV ----------
function makeWav(seconds, freq, bpm) {
  const sr = 22050, n = Math.floor(sr * seconds);
  const buf = Buffer.alloc(44 + n * 2);
  buf.write('RIFF', 0); buf.writeUInt32LE(36 + n * 2, 4); buf.write('WAVE', 8);
  buf.write('fmt ', 12); buf.writeUInt32LE(16, 16); buf.writeUInt16LE(1, 20); buf.writeUInt16LE(1, 22);
  buf.writeUInt32LE(sr, 24); buf.writeUInt32LE(sr * 2, 28); buf.writeUInt16LE(2, 32); buf.writeUInt16LE(16, 34);
  buf.write('data', 36); buf.writeUInt32LE(n * 2, 40);
  const beat = 60 / bpm;
  let seed = 1;
  const rnd = () => ((seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff) * 2 - 1;
  for (let i = 0; i < n; i++) {
    const t = i / sr, tb = t % beat, th = t % (beat / 2);
    let v = 0.25 * Math.sin(2 * Math.PI * freq * t) * (0.6 + 0.4 * Math.sin(t * 0.7));
    v += 0.7 * Math.sin(2 * Math.PI * (60 + 90 * Math.exp(-tb * 30)) * tb) * Math.exp(-tb * 9); // kick
    v += 0.18 * rnd() * Math.exp(-th * 40); // hat
    buf.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round(v * 0.6 * 32767))), 44 + i * 2);
  }
  return buf;
}

// ---------- harness ----------
const results = [];
let failed = 0;
function check(name, cond, extra) {
  results.push({ name, ok: !!cond });
  if (!cond) { failed++; console.log('  ✗ ' + name + (extra !== undefined ? '  → ' + JSON.stringify(extra) : '')); }
  else console.log('  ✓ ' + name);
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function shot(page, name) {
  const vp = page.viewportSize();
  const file = path.join(SHOTS, `${vp.width}x${vp.height}-${name}.png`);
  await page.screenshot({ path: file });
  const over = await overflowCheck(page);
  if (over.length) console.log(`    ! overflow on ${name}: ` + JSON.stringify(over.slice(0, 5)));
  check(`no layout overflow: ${name} @${vp.width}x${vp.height}`, over.length === 0, over.slice(0, 5));
  return file;
}

/** visible elements of the active screen / open modals that stick out of the viewport */
function overflowCheck(page) {
  return page.evaluate(() => {
    const W = innerWidth, H = innerHeight, bad = [];
    const roots = [document.querySelector('.screen.active'), ...document.querySelectorAll('.modal')].filter(Boolean);
    roots.forEach((root) => {
      root.querySelectorAll('*').forEach((el) => {
        if (el.closest('.song-list, .settings-body, .jobs, .rank-stage, #play-stage, .topbar .ribbon')) return; // scrollers + intentional left bleed of the header ribbon
        const cs = getComputedStyle(el);
        if (cs.display === 'none' || cs.visibility === 'hidden' || el.offsetParent === null) return;
        const r = el.getBoundingClientRect();
        if (r.width === 0 || r.height === 0) return;
        if (r.right > W + 1 || r.bottom > H + 1 || r.left < -1 || r.top < -1) {
          bad.push((el.id ? '#' + el.id : el.className || el.tagName) + ` [${Math.round(r.left)},${Math.round(r.top)},${Math.round(r.right)},${Math.round(r.bottom)}]`);
        }
      });
    });
    return bad;
  });
}

const dbg = (page) => page.evaluate(() => PB.UI._debug());
async function waitScreen(page, name, timeout = 5000) {
  await page.waitForFunction((n) => window.PB && PB.UI && PB.UI._debug().screen === n, name, { timeout });
  await sleep(320); // transition
}
async function waitJobsDone(page, timeout = 60000) {
  await page.waitForFunction(() => { const b = document.querySelector('#jobs-close'); return b && !b.disabled; }, null, { timeout });
}
async function pressKey(page, key, n = 1) { for (let i = 0; i < n; i++) { await page.keyboard.press(key); await sleep(60); } }

async function addFilesViaPicker(page, files) {
  await page.setInputFiles('#file-input', files);
}

(async () => {
  console.log(`PRISMA BEAT shell test — mode: ${MODE}\n  page: ${URL}`);
  const browser = await chromium.launch();
  const context = await browser.newContext({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 1 });
  const page = await context.newPage();
  const errors = [];
  page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
  page.on('pageerror', (e) => errors.push('pageerror: ' + e.message));

  try {
    await page.goto(URL);
    await page.evaluate(async () => { await PB.Storage.clearAll(); localStorage.clear(); });
    await page.reload();
    await page.waitForFunction(() => window.PB && PB.UI && PB.UI._debug().screen === 'title');
    await sleep(600);

    // ---------- title ----------
    console.log('\n[title]');
    check('title screen visible', await page.isVisible('#screen-title.active'));
    await shot(page, '01-title');

    // ---------- empty library ----------
    await page.keyboard.press('Enter');
    await waitScreen(page, 'select');
    check('Enter on title → select', (await dbg(page)).screen === 'select');
    check('empty library message', await page.isVisible('#empty-lib'));
    await shot(page, '02-select-empty');

    // ---------- add songs (picker) ----------
    console.log('\n[add songs]');
    await page.evaluate(() => { window.__stubGenDelay = 120; });
    const wavA = makeWav(9, 440, 120), wavB = makeWav(7, 523, 140), wavC = makeWav(6, 330, 96);
    await addFilesViaPicker(page, [
      { name: 'Aurora Lane - 프리즘 테스트.wav', mimeType: 'audio/wav', buffer: wavA },
      { name: '별빛_전주곡.wav', mimeType: 'audio/wav', buffer: wavB },
      { name: 'broken-file.mp3', mimeType: 'audio/mpeg', buffer: Buffer.from('this is definitely not audio data '.repeat(40)) },
      { name: 'Midnight Spectra — Glass Horizon (Extended Night Mix With A Very Long Title).wav', mimeType: 'audio/wav', buffer: wavC }
    ]);
    await page.waitForSelector('.modal .jobs .job');
    await sleep(STUB ? 700 : 400);
    await shot(page, '03-add-progress');
    await waitJobsDone(page);
    await sleep(300);
    await shot(page, '04-add-done');
    const jobState = await page.evaluate(() => [...document.querySelectorAll('.job')].map((j) => j.className));
    check('3 jobs succeeded', jobState.filter((c) => c.includes('done')).length === 3, jobState);
    check('undecodable file shows graceful error', jobState.filter((c) => c.includes('error')).length === 1, jobState);
    await page.keyboard.press('Enter'); // focused "확인"
    await sleep(500);
    let d = await dbg(page);
    check('modal closed', d.modals === 0, d.modals);
    check('library shows 3 songs', d.songs.length === 3, d.songs.length);
    check('artist/title parsed from "아티스트 - 제목"', d.songs.some((s) => s.artist === 'Aurora Lane' && s.title === '프리즘 테스트'), d.songs);
    check('underscore name parsed', d.songs.some((s) => s.title === '별빛 전주곡' && s.artist === ''), d.songs);
    check('decoded buffers cached (<=3)', d.cache.length > 0 && d.cache.length <= 3, d.cache);
    await sleep(600);
    const log1 = await page.evaluate(() => (window.__pbLog || []).filter((e) => e[0] === 'preview').length);
    if (STUB) check('preview started on selection', log1 > 0, log1);

    // navigate + difficulty
    await pressKey(page, 'ArrowUp');
    await pressKey(page, 'ArrowRight');
    d = await dbg(page);
    check('ArrowRight changes difficulty', d.diff === 'hard', d.diff);
    await pressKey(page, 'ArrowLeft');
    await sleep(400);
    await shot(page, '05-select');

    // wheel
    const selBefore = (await dbg(page)).sel;
    await page.mouse.move(400, 450);
    await page.mouse.wheel(0, selBefore > 0 ? -120 : 120);
    await sleep(200);
    check('wheel moves selection', (await dbg(page)).sel !== selBefore);

    // pick first song by click
    await page.click('#song-list .song-card >> nth=0');
    await sleep(200);
    check('click selects card', (await dbg(page)).sel === 0);

    // ---------- play ----------
    console.log('\n[play]');
    await page.keyboard.press('Enter');
    await waitScreen(page, 'play');
    await page.waitForFunction(() => PB.UI._debug().hasGame, null, { timeout: 10000 });
    await sleep(STUB ? 500 : 2500);
    await shot(page, '06-play');
    await page.keyboard.press('Escape');
    await sleep(400);
    check('Esc opens DOM pause menu', await page.isVisible('#pause-menu.open'));
    await shot(page, '07-pause');
    if (STUB) {
      const creates0 = await page.evaluate(() => __pbLog.filter((e) => e[0] === 'game.create').length);
      await pressKey(page, 'ArrowDown');
      await page.keyboard.press('Enter'); // 다시 시작
      await sleep(400);
      const creates1 = await page.evaluate(() => __pbLog.filter((e) => e[0] === 'game.create').length);
      check('"다시 시작" recreates the game', creates1 === creates0 + 1, [creates0, creates1]);
      check('pause menu closed after restart', !(await page.isVisible('#pause-menu.open')));
      await page.keyboard.press('Escape');
      await sleep(250);
      await page.keyboard.press('Enter'); // 계속하기 (focused)
      await sleep(250);
      check('계속하기 closes pause menu', !(await page.isVisible('#pause-menu.open')));
      // finish the song
      await page.evaluate(() => PB.Game._last.finish());
    } else {
      // real engine: restart from the pause menu, then let the (short) song finish under autoplay
      await page.evaluate(() => { PB.Core.settings.autoplay = true; PB.Core.saveSettings(); });
      await pressKey(page, 'ArrowDown');
      await page.keyboard.press('Enter'); // 다시 시작 → new game with autoplay
      await sleep(400);
      check('pause menu closed after restart (engine)', !(await page.isVisible('#pause-menu.open')));
      await sleep(3500);
      await shot(page, '06b-play-autoplay');
      await page.keyboard.press('Escape');
      await sleep(400);
      check('engine Esc → onPauseChange(true) → pause menu', await page.isVisible('#pause-menu.open'));
      await page.keyboard.press('Enter'); // 계속하기
      await sleep(300);
      check('계속하기 → engine resume, menu closed', !(await page.isVisible('#pause-menu.open')));
      await sleep(1500);
      await shot(page, '06c-play-resumed');
      await waitScreen(page, 'result', 40000);
      await sleep(2600);
      await shot(page, '08-result-engine');
      const rk = await page.textContent('#rank-letter');
      check('engine result → valid rank', ['SS', 'S', 'A', 'B', 'C', 'D'].includes(rk), rk);
      const sc = +(await page.textContent('#result-score')).replace(/,/g, '');
      check('engine result → score in range', sc >= 0 && sc <= 1000000, sc);
      const counts = await page.$$eval('.jb-count', (els) => els.map((e) => +e.textContent.replace(/,/g, '')));
      check('engine result → judgement counts present', counts.length === 4 && counts.reduce((a, b) => a + b, 0) > 0, counts);
      await page.evaluate(() => { PB.Core.settings.autoplay = false; PB.Core.saveSettings(); });
    }

    if (STUB) {
      // ---------- result ----------
      console.log('\n[result]');
      await waitScreen(page, 'result');
      await sleep(2600);
      await shot(page, '08-result');
      check('rank letter shown', (await page.textContent('#rank-letter')) === 'S');
      check('score counted up', (await page.textContent('#result-score')).replace(/,/g, '') === '0962345');
      check('NEW RECORD badge', await page.isVisible('.badge.newrec'));
      await page.keyboard.press('Enter');
      await waitScreen(page, 'select');
      d = await dbg(page);
      check('best saved for song', d.songs[d.sel].best && d.songs[d.sel].best[d.diff] && d.songs[d.sel].best[d.diff].score === 962345, d.songs[d.sel].best);
      await sleep(300);
      await shot(page, '09-select-with-record');

      // retry from result via R
      await page.keyboard.press('Enter');
      await waitScreen(page, 'play');
      await page.waitForFunction(() => PB.UI._debug().hasGame);
      await page.evaluate(() => PB.Game._last.finish({ score: 1000000, maxCombo: 50, totalNotes: 50, counts: { perfect: 50, great: 0, good: 0, miss: 0 }, accuracy: 100, rank: 'SS', fullCombo: true, allPerfect: true, early: 0, late: 0 }));
      await waitScreen(page, 'result');
      await sleep(2600);
      await shot(page, '10-result-ap');
      check('ALL PERFECT badge', await page.isVisible('.badge.ap'));
      await page.keyboard.press('KeyR');
      await waitScreen(page, 'play');
      await page.waitForFunction(() => PB.UI._debug().hasGame);
      check('R on result retries', (await dbg(page)).screen === 'play');
      await page.evaluate(() => PB.Game._last.finish({ score: 512000, maxCombo: 10, totalNotes: 50, counts: { perfect: 10, great: 10, good: 10, miss: 20 }, accuracy: 50, rank: 'D', fullCombo: false, allPerfect: false, early: 9, late: 11 }));
      await waitScreen(page, 'result');
      await sleep(2600);
      await shot(page, '11-result-d');
      check('no NEW RECORD for worse score', !(await page.isVisible('.badge.newrec')));
      await page.keyboard.press('Escape');
      await waitScreen(page, 'select');
    } else {
      await page.evaluate(() => PB.UI.show('select', 'back'));
      await waitScreen(page, 'select');
    }

    // ---------- settings ----------
    console.log('\n[settings]');
    await page.click('#btn-settings');
    await waitScreen(page, 'settings');
    await sleep(200);
    await pressKey(page, 'ArrowRight', 2); // noteSpeed 8 → 9
    await pressKey(page, 'ArrowDown', 2); // → autoplay
    await page.keyboard.press('Enter');
    await sleep(100);
    let s = await page.evaluate(() => PB.Core.settings);
    check('keyboard adjusts noteSpeed', s.noteSpeed === 9, s.noteSpeed);
    check('Enter toggles autoplay', s.autoplay === true, s.autoplay);
    await page.click('.set-row[data-key="autoplay"]');
    s = await page.evaluate(() => PB.Core.settings);
    check('click toggles autoplay back', s.autoplay === false);
    // key rebinding with conflict → swap
    await page.click('.keycap[data-kind="keysTap"][data-idx="0"]');
    await sleep(100);
    await shot(page, '12-settings-capture');
    await page.keyboard.press('KeyD');
    await sleep(200);
    s = await page.evaluate(() => PB.Core.settings);
    check('rebind with conflict swaps keys', s.keysTap[0] === 'KeyD' && s.keysTap[1] === 'KeyS', s.keysTap);
    await page.click('.keycap[data-kind="keysFlick"][data-idx="5"]');
    await page.keyboard.press('Semicolon');
    await sleep(100);
    s = await page.evaluate(() => PB.Core.settings);
    check('rebind flick key', s.keysFlick[5] === 'Semicolon', s.keysFlick);
    await page.click('.keycap[data-kind="keysFlick"][data-idx="4"]');
    await page.keyboard.press('Escape');
    s = await page.evaluate(() => PB.Core.settings);
    check('Esc cancels capture', s.keysFlick[4] === 'KeyI' && (await dbg(page)).capture === false && (await dbg(page)).screen === 'settings');
    // drag slider: music volume
    const sl = await page.$('.set-row[data-key="musicVolume"] .slider');
    const box = await sl.boundingBox();
    await page.mouse.click(box.x + box.width * 0.25, box.y + box.height / 2);
    s = await page.evaluate(() => PB.Core.settings);
    check('slider click sets music volume', Math.abs(s.musicVolume - 0.25) < 0.051, s.musicVolume);
    await sleep(2800);
    await page.mouse.move(5, 5);
    await shot(page, '13-settings');

    // ---------- persistence across reload ----------
    console.log('\n[persistence]');
    await page.reload();
    await page.waitForFunction(() => window.PB && PB.UI && PB.UI._debug().songs.length > 0, null, { timeout: 5000 }).catch(() => {});
    s = await page.evaluate(() => PB.Core.settings);
    check('settings persist across reload', s.noteSpeed === 9 && s.keysTap[0] === 'KeyD' && s.keysFlick[5] === 'Semicolon', s);
    d = await dbg(page);
    check('songs persist across reload', d.songs.length === 3, d.songs.length);
    if (STUB) check('best score persists', d.songs.some((x) => x.best && x.best.hard && x.best.hard.score === 1000000) || d.songs.some((x) => x.best && Object.values(x.best).some((b) => b && b.score === 1000000)), d.songs.map((x) => x.best));

    // ---------- song menu: rename ----------
    console.log('\n[song menu]');
    await page.keyboard.press('Enter');
    await waitScreen(page, 'select');
    await page.keyboard.press('KeyM');
    await sleep(350);
    await shot(page, '14-song-menu');
    await page.keyboard.press('Enter'); // 정보 편집 (first item focused)
    await sleep(350);
    await page.fill('#ed-title', '이름 바꾼 곡');
    await page.fill('#ed-artist', '새 아티스트');
    await shot(page, '15-edit-info');
    await page.keyboard.press('Enter');
    await sleep(500);
    d = await dbg(page);
    check('rename works', d.songs.some((x) => x.title === '이름 바꾼 곡' && x.artist === '새 아티스트'), d.songs.map((x) => x.title));
    check('renamed song stays selected', d.songs[d.sel].title === '이름 바꾼 곡');

    // per-song offset
    await page.keyboard.press('KeyM');
    await sleep(300);
    await page.click('.menu-list [data-act="offset"]');
    await sleep(350);
    await pressKey(page, 'ArrowRight', 3);
    await page.click('.modal-actions .btn-primary');
    await sleep(400);
    await shot(page, '16-after-offset');
    d = await dbg(page);
    check('per-song offset saved', d.songs[d.sel].offsetMs === 3, d.songs[d.sel].offsetMs);
    if (STUB) {
      await page.keyboard.press('Enter');
      await waitScreen(page, 'play');
      await page.waitForFunction(() => PB.UI._debug().hasGame);
      const off = await page.evaluate(() => PB.Game._last.opts.settings.audioOffsetMs);
      check('song offset added to settings.audioOffsetMs', off === 3, off);
      await page.keyboard.press('Escape');
      await sleep(250);
      await pressKey(page, 'ArrowUp'); // wrap → 곡 선택으로
      await page.keyboard.press('Enter');
      await waitScreen(page, 'select');
      check('곡 선택으로 from pause', (await dbg(page)).screen === 'select');
    }

    // regenerate
    await page.keyboard.press('KeyM');
    await sleep(300);
    await page.click('.menu-list [data-act="regen"]');
    await sleep(300);
    await page.keyboard.press('ArrowRight');
    await page.keyboard.press('Enter'); // confirm (primary)
    await waitJobsDone(page);
    await shot(page, '17-regen-done');
    await page.keyboard.press('Enter');
    await sleep(400);
    d = await dbg(page);
    check('regenerate resets bests', DIFFS().every((k) => !d.songs[d.sel].best[k]), d.songs[d.sel].best);

    // delete
    const before = d.songs.length;
    await page.keyboard.press('KeyM');
    await sleep(300);
    await page.click('.menu-list [data-act="delete"]');
    await sleep(350);
    await shot(page, '18-delete-confirm');
    await page.keyboard.press('Enter'); // focused = 취소 → cancels
    await sleep(300);
    check('delete cancel keeps song', (await dbg(page)).songs.length === before);
    await page.keyboard.press('KeyM');
    await sleep(300);
    await page.click('.menu-list [data-act="delete"]');
    await sleep(300);
    await page.click('.modal-actions .btn-danger');
    await sleep(500);
    d = await dbg(page);
    check('delete works', d.songs.length === before - 1, d.songs.length);
    await page.reload();
    await page.waitForFunction(() => PB.UI._debug().songs.length > 0);
    check('delete persists across reload', (await dbg(page)).songs.length === before - 1);

    // ---------- drag & drop ----------
    console.log('\n[drag & drop]');
    const b64 = makeWav(5, 600, 128).toString('base64');
    await page.evaluate((b64) => {
      const bin = atob(b64), u8 = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) u8[i] = bin.charCodeAt(i);
      const dt = new DataTransfer();
      dt.items.add(new File([u8], 'Drop Artist - 드롭 테스트.wav', { type: 'audio/wav' }));
      window.__dt = dt;
      window.dispatchEvent(new DragEvent('dragenter', { dataTransfer: dt, bubbles: true, cancelable: true }));
    }, b64);
    await sleep(250);
    check('drop overlay shows', await page.isVisible('#drop-zone.show'));
    await shot(page, '19-drop-overlay');
    await page.evaluate(() => document.body.dispatchEvent(new DragEvent('drop', { dataTransfer: window.__dt, bubbles: true, cancelable: true })));
    await waitJobsDone(page);
    await page.keyboard.press('Enter');
    await sleep(700);
    d = await dbg(page);
    check('drag & drop adds song', d.songs.some((x) => x.title === '드롭 테스트' && x.artist === 'Drop Artist'), d.songs.map((x) => x.title));
    check('drop → select screen', d.screen === 'select');

    // ---------- 1280x720 tour ----------
    console.log('\n[1280x720]');
    await page.setViewportSize({ width: 1280, height: 720 });
    await page.evaluate(() => PB.UI.show('title', 'none'));
    await sleep(700);
    await shot(page, '01-title');
    await page.keyboard.press('Enter');
    await waitScreen(page, 'select');
    await sleep(300);
    await shot(page, '05-select');
    await page.keyboard.press('KeyM');
    await sleep(350);
    await shot(page, '14-song-menu');
    await page.keyboard.press('Escape');
    await sleep(250);
    if (STUB) {
      await pressKey(page, 'ArrowRight', 3);
      await page.keyboard.press('Enter');
      await waitScreen(page, 'play');
      await page.waitForFunction(() => PB.UI._debug().hasGame);
      await page.keyboard.press('Escape');
      await sleep(400);
      await shot(page, '07-pause');
      await page.keyboard.press('Escape');
      await page.evaluate(() => PB.Game._last.finish());
      await waitScreen(page, 'result');
      await sleep(2600);
      await shot(page, '08-result');
      await page.keyboard.press('Enter');
      await waitScreen(page, 'select');
    }
    await page.click('#btn-settings');
    await waitScreen(page, 'settings');
    await sleep(200);
    await shot(page, '13-settings');
    await page.keyboard.press('Escape');
    await waitScreen(page, 'select');
    check('Esc from settings returns to select', (await dbg(page)).screen === 'select');
    // empty library at 1280
    await page.evaluate(async () => { await PB.Storage.clearAll(); await PB.UI.refreshLibrary(); });
    await sleep(300);
    await shot(page, '02-select-empty');
    // add-progress modal at 1280
    await page.evaluate(() => { window.__stubGenDelay = 200; });
    await addFilesViaPicker(page, [{ name: 'Aurora Lane - 프리즘 테스트.wav', mimeType: 'audio/wav', buffer: wavA }, { name: 'broken.ogg', mimeType: 'audio/ogg', buffer: Buffer.from('nope'.repeat(100)) }]);
    await page.waitForSelector('.modal .jobs .job');
    await sleep(900);
    await shot(page, '03-add-progress');
    await waitJobsDone(page);
    await page.keyboard.press('Enter');
    await sleep(500);
  } catch (err) {
    failed++;
    console.log('  ✗ EXCEPTION: ' + (err && err.stack || err));
    try { await page.screenshot({ path: path.join(SHOTS, 'zz-failure.png') }); } catch (e) { /* ignore */ }
  }

  const relevant = errors.filter((e) => !/favicon/i.test(e));
  check('no console errors', relevant.length === 0, relevant);
  await browser.close();
  console.log(`\n${results.length - failed}/${results.length} checks passed (${MODE}). Screenshots: ${SHOTS}`);
  process.exit(failed ? 1 : 0);
})();

function DIFFS() { return ['easy', 'normal', 'hard', 'expert']; }
