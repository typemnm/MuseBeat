window.PB = window.PB || {};
(function () {
  'use strict';
  // TEST STUB for PB.ChartGen: fake progress + simple deterministic charts.
  // Mimics the contract: opts.bpm (finite, 40..300) forces the tempo, otherwise "auto" = 120; bpmAuto is always 120.
  var log = window.__pbLog = window.__pbLog || [];
  var LEVEL = { easy: 6, normal: 12, hard: 19, expert: 26 };
  var DENS = { easy: 1.5, normal: 2.6, hard: 4, expert: 5.8 };
  function makeChart(diff, dur, bpm) {
    var notes = [], beat = 60 / bpm, step = 1 / DENS[diff], i = 0;
    for (var t = 1.6; t < dur - 0.5; t += step) {
      var q = Math.round(t / (beat / 2)) * (beat / 2);
      var type = i % 11 === 5 ? 'hold' : (i % 13 === 7 ? 'flick' : 'tap');
      var n = { t: +q.toFixed(4), lane: (i * 7 + (i >> 1)) % 6, type: type };
      if (type === 'hold') n.dur = 0.6;
      notes.push(n); i++;
    }
    return { version: 1, difficulty: diff, level: LEVEL[diff], notes: notes };
  }
  PB.ChartGen = {
    generate: function (buf, opts) {
      opts = opts || {};
      log.push(['chartgen.generate', opts.bpm]);
      var forced = typeof opts.bpm === 'number' && isFinite(opts.bpm) && opts.bpm >= 40 && opts.bpm <= 300;
      var stages = ['다운믹스', '스펙트럼 분석', '온셋 검출', 'BPM 추정', '채보 배치'];
      return new Promise(function (resolve) {
        var k = 0;
        (function step() {
          if (k <= 10) {
            if (opts.onProgress) opts.onProgress(k / 10, stages[Math.min(4, Math.floor(k / 2.2))]);
            k++; setTimeout(step, window.__stubGenDelay || 40); return;
          }
          var dur = buf.duration, bpm = forced ? opts.bpm : 120;
          resolve({ bpm: bpm, bpmAuto: 120, offset: 0.1, duration: dur, previewStart: Math.min(2, dur / 3),
            charts: { easy: makeChart('easy', dur, bpm), normal: makeChart('normal', dur, bpm), hard: makeChart('hard', dur, bpm), expert: makeChart('expert', dur, bpm) } });
        })();
      });
    }
  };
})();
