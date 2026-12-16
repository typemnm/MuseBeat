window.PB = window.PB || {};
(function () {
  'use strict';
  // TEST STUB for PB.Game: draws a fake highway, Esc toggles pause, finish() via test hook
  var log = window.__pbLog = window.__pbLog || [];
  function create(o) {
    var canvas = o.canvas, ctx = canvas.getContext('2d'), raf = 0, paused = false, dead = false, t0 = performance.now();
    function size() {
      var p = canvas.parentElement, d = window.devicePixelRatio || 1;
      canvas.width = p.clientWidth * d; canvas.height = p.clientHeight * d;
    }
    function draw() {
      if (dead) return;
      raf = requestAnimationFrame(draw);
      var W = canvas.width, H = canvas.height, t = (performance.now() - t0) / 1000;
      ctx.fillStyle = '#070a20'; ctx.fillRect(0, 0, W, H);
      var cx = W / 2, top = H * 0.05, bot = H, wt = W * 0.06, wb = W * 0.5;
      for (var i = 0; i <= 6; i++) {
        ctx.strokeStyle = 'rgba(138,125,255,0.5)'; ctx.beginPath();
        ctx.moveTo(cx - wt / 2 + wt * i / 6, top); ctx.lineTo(cx - wb / 2 + wb * i / 6, bot); ctx.stroke();
      }
      ctx.fillStyle = '#4de8ff'; ctx.fillRect(cx - wb * 0.4, H * 0.8 - 2, wb * 0.8, 4);
      ctx.fillStyle = '#eef3ff'; ctx.font = (H * 0.03) + 'px sans-serif'; ctx.textAlign = 'center';
      ctx.fillText('STUB GAME · ' + o.meta.title + ' · ' + o.meta.difficulty + ' ' + o.meta.level + (o.settings.autoplay ? ' · AUTO' : ''), cx, H * 0.1);
      ctx.fillText('t=' + t.toFixed(1) + (paused ? ' (paused)' : ''), cx, H * 0.15);
    }
    function onKey(e) {
      if (e.code === 'Escape') { paused = !paused; o.onPauseChange && o.onPauseChange(paused); }
    }
    var api = {
      opts: o,
      start: function () { log.push(['game.start', o.meta.title, o.meta.difficulty, o.settings.audioOffsetMs]); size(); draw(); window.addEventListener('keydown', onKey); },
      pause: function () { if (!paused) { paused = true; log.push(['game.pause']); } },
      resume: function () { paused = false; log.push(['game.resume']); o.onPauseChange && o.onPauseChange(false); },
      destroy: function () { dead = true; cancelAnimationFrame(raf); window.removeEventListener('keydown', onKey); log.push(['game.destroy']); },
      finish: function (r) {
        var total = o.chart.notes.reduce(function (a, n) { return a + (n.type === 'hold' ? 2 : 1); }, 0);
        var res = r || { score: 962345, maxCombo: total - 3, totalNotes: total,
          counts: { perfect: total - 12, great: 7, good: 3, miss: 2 }, accuracy: 97.42, rank: 'S',
          fullCombo: false, allPerfect: false, early: 6, late: 4 };
        o.onFinish(res);
      },
      _debug: function () { return { songTime: (performance.now() - t0) / 1000, score: 0, combo: 0, counts: {}, state: paused ? 'paused' : 'playing' }; }
    };
    PB.Game._last = api;
    log.push(['game.create', o.audioBuffer && o.audioBuffer.duration, o.chart && o.chart.notes.length]);
    return api;
  }
  PB.Game = { create: create, _last: null };
})();
