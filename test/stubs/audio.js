window.PB = window.PB || {};
(function () {
  'use strict';
  // TEST STUB for PB.Audio (ENGINE owns the real js/audio.js)
  var log = window.__pbLog = window.__pbLog || [];
  var A = {
    ctx: null,
    ensure: function () {
      if (!A.ctx) { A.ctx = new (window.AudioContext || window.webkitAudioContext)(); log.push(['ensure']); }
      try { A.ctx.resume(); } catch (e) { /* ignore */ }
      return Promise.resolve(A.ctx);
    },
    decode: function (ab) {
      var c = A.ctx || new OfflineAudioContext(1, 1, 44100);
      return c.decodeAudioData(ab);
    },
    now: function () { return A.ctx ? A.ctx.currentTime : 0; },
    setVolumes: function (v) { log.push(['setVolumes', v.music, v.sfx]); },
    sfx: function (name) { log.push(['sfx', name]); },
    preview: function (buf, start) { log.push(['preview', buf && buf.duration, start]); },
    stopPreview: function () { log.push(['stopPreview']); }
  };
  PB.Audio = A;
})();
