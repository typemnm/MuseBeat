window.PB = window.PB || {};
/*
 * PB.Audio — AudioContext 관리, 음악/효과음 버스, 신시사이즈 효과음, 미리듣기.
 * 효과음은 전부 수식으로 합성한 AudioBuffer를 한 번만 만들어 두고 BufferSource로 즉시 재생한다(저지연).
 */
(function () {
  'use strict';

  var A = {
    ctx: null,
    musicBus: null,   // 게임 음악/미리듣기 → musicBus → master
    sfxBus: null,     // 효과음 → sfxBus → master
    master: null,
    _vol: { music: 0.8, sfx: 0.7 },
    _sfx: null,       // name → AudioBuffer
    _preview: null
  };

  var Ctor = window.AudioContext || window.webkitAudioContext;

  function createCtx() {
    if (A.ctx) return A.ctx;
    if (!Ctor) return null;
    var ctx;
    try { ctx = new Ctor({ latencyHint: 'interactive' }); }
    catch (e) { ctx = new Ctor(); }
    A.ctx = ctx;
    A.master = ctx.createGain();
    A.master.gain.value = 1;
    // 가벼운 리미터 — 효과음이 많이 겹쳐도 클리핑 방지
    var comp = null;
    try {
      comp = ctx.createDynamicsCompressor();
      comp.threshold.value = -6; comp.knee.value = 6; comp.ratio.value = 8;
      comp.attack.value = 0.002; comp.release.value = 0.12;
    } catch (e) { comp = null; }
    if (comp) { A.master.connect(comp); comp.connect(ctx.destination); }
    else A.master.connect(ctx.destination);
    A.musicBus = ctx.createGain();
    A.sfxBus = ctx.createGain();
    A.musicBus.gain.value = A._vol.music;
    A.sfxBus.gain.value = A._vol.sfx;
    A.musicBus.connect(A.master);
    A.sfxBus.connect(A.master);
    buildSfx(ctx);
    return ctx;
  }

  A.ensure = function () {
    var ctx = createCtx();
    if (!ctx) return Promise.reject(new Error('Web Audio API를 지원하지 않는 브라우저입니다.'));
    if (ctx.state === 'suspended' && ctx.resume) {
      return ctx.resume().then(function () { return ctx; }, function () { return ctx; });
    }
    return Promise.resolve(ctx);
  };

  /*
   * 지금 귀에 들리는 소리의 AudioContext 시각(초). ctx.currentTime / start(when)과 같은 축이며
   * getOutputTimestamp로 출력 지연을 반영한다(Game._ctxNow와 같은 계산). ctx가 없으면 0.
   * 50ms 미만의 역행은 직전 값으로 고정(단조 증가).
   */
  var lastNow = -1e9;
  A.now = function () {
    var ctx = A.ctx;
    if (!ctx) return 0;
    var t;
    var ts = ctx.getOutputTimestamp ? ctx.getOutputTimestamp() : null;
    if (ts && ts.performanceTime > 0 && ts.contextTime > 0) {
      t = ts.contextTime + (performance.now() - ts.performanceTime) / 1000;
      var ct = ctx.currentTime;
      if (t > ct + 0.05 || t < ct - 0.5) t = ct - (ctx.outputLatency || ctx.baseLatency || 0);
    } else {
      t = ctx.currentTime - (ctx.outputLatency || ctx.baseLatency || 0);
    }
    if (t < lastNow && lastNow - t < 0.05) t = lastNow;
    lastNow = t;
    return t;
  };

  A.decode = function (arrayBuffer) {
    var ctx = createCtx();
    if (!ctx) return Promise.reject(new Error('Web Audio API를 지원하지 않는 브라우저입니다.'));
    return new Promise(function (resolve, reject) {
      var done = false;
      function ok(b) { if (!done) { done = true; resolve(b); } }
      function fail(e) { if (!done) { done = true; reject(e || new Error('오디오 디코딩 실패')); } }
      try {
        var p = ctx.decodeAudioData(arrayBuffer, ok, fail);
        if (p && p.then) p.then(ok, fail);
      } catch (e) { fail(e); }
    });
  };

  function clamp01(v, d) { v = +v; if (!isFinite(v)) return d; return v < 0 ? 0 : v > 1 ? 1 : v; }

  A.setVolumes = function (v) {
    v = v || {};
    if (v.music != null) A._vol.music = clamp01(v.music, A._vol.music);
    if (v.sfx != null) A._vol.sfx = clamp01(v.sfx, A._vol.sfx);
    if (A.ctx) {
      var t = A.ctx.currentTime;
      A.musicBus.gain.setTargetAtTime(A._vol.music, t, 0.015);
      A.sfxBus.gain.setTargetAtTime(A._vol.sfx, t, 0.015);
    }
  };

  A.sfx = function (name) {
    var ctx = A.ctx;
    if (!ctx || !A._sfx) return;
    var buf = A._sfx[name];
    if (!buf || A._vol.sfx <= 0) return;
    if (ctx.state === 'suspended' && ctx.resume) { try { ctx.resume(); } catch (e) {} }
    try {
      var src = ctx.createBufferSource();
      src.buffer = buf;
      src.connect(A.sfxBus);
      src.start(0);
    } catch (e) { /* ignore */ }
  };

  /* ---------------- 미리듣기 ---------------- */
  var PREVIEW_LEN = 15, FADE_IN = 0.9, FADE_OUT = 1.6, GAP = 0.35;

  A.preview = function (audioBuffer, startSec) {
    A.stopPreview();
    var ctx = createCtx();
    if (!ctx || !audioBuffer) return;
    if (ctx.state === 'suspended' && ctx.resume) { try { ctx.resume(); } catch (e) {} }
    var dur = audioBuffer.duration;
    var len = Math.min(PREVIEW_LEN, dur);
    var st = Math.max(0, Math.min(+startSec || 0, dur - len));
    var token = { stopped: false, src: null, gain: null, timer: 0 };
    A._preview = token;

    function cycle() {
      if (token.stopped) return;
      var t0 = ctx.currentTime + 0.03;
      var g = ctx.createGain();
      g.gain.setValueAtTime(0, t0);
      g.gain.linearRampToValueAtTime(1, t0 + Math.min(FADE_IN, len / 3));
      g.gain.setValueAtTime(1, t0 + Math.max(len - FADE_OUT, len * 0.6));
      g.gain.linearRampToValueAtTime(0, t0 + len);
      g.connect(A.musicBus);
      var src = ctx.createBufferSource();
      src.buffer = audioBuffer;
      src.connect(g);
      src.start(t0, st, len);
      token.src = src; token.gain = g;
      token.timer = setTimeout(function () {
        try { g.disconnect(); } catch (e) {}
        cycle();
      }, (len + GAP) * 1000);
    }
    cycle();
  };

  A.stopPreview = function () {
    var p = A._preview;
    if (!p) return;
    A._preview = null;
    p.stopped = true;
    clearTimeout(p.timer);
    var ctx = A.ctx;
    if (ctx && p.gain && p.src) {
      var t = ctx.currentTime;
      try {
        p.gain.gain.cancelScheduledValues(t);
        p.gain.gain.setValueAtTime(p.gain.gain.value, t);
        p.gain.gain.linearRampToValueAtTime(0, t + 0.25);
        p.src.stop(t + 0.3);
      } catch (e) { try { p.src.stop(); } catch (e2) {} }
      var g = p.gain;
      setTimeout(function () { try { g.disconnect(); } catch (e) {} }, 500);
    }
  };

  /* ---------------- 효과음 합성 ---------------- */
  // 간단한 결정적 노이즈
  var seed = 0x2f6b1a3d;
  function rnd() { seed ^= seed << 13; seed ^= seed >>> 17; seed ^= seed << 5; return ((seed >>> 0) / 4294967296) * 2 - 1; }

  // partials: [ratio, amp, decaySec]
  function bell(out, sr, at, f, amp, partials, attack) {
    var n = out.length, i0 = Math.floor(at * sr);
    attack = attack || 0.002;
    for (var p = 0; p < partials.length; p++) {
      var pr = partials[p], fr = f * pr[0], a = amp * pr[1], dec = pr[2];
      if (fr > sr * 0.45) continue;
      var w = 2 * Math.PI * fr / sr, kd = Math.exp(-1 / (dec * sr)), env = 1;
      var maxLen = Math.min(n - i0, Math.ceil(dec * 9 * sr));
      for (var i = 0; i < maxLen; i++) {
        var t = i / sr;
        var att = t < attack ? t / attack : 1;
        out[i0 + i] += Math.sin(w * i) * a * env * att;
        env *= kd;
      }
    }
  }

  function noiseBurst(out, sr, at, amp, decay, hp) {
    var i0 = Math.floor(at * sr), n = Math.min(out.length - i0, Math.ceil(decay * 8 * sr));
    var kd = Math.exp(-1 / (decay * sr)), env = 1, prev = 0, lp = 0;
    for (var i = 0; i < n; i++) {
      var x = rnd();
      var y;
      if (hp) { y = x - prev; prev = x; } else { lp += (x - lp) * 0.08; y = lp * 3; }
      out[i0 + i] += y * amp * env;
      env *= kd;
    }
  }

  function chirp(out, sr, at, f0, f1, sweep, amp, decay, harm) {
    var i0 = Math.floor(at * sr), n = Math.min(out.length - i0, Math.ceil((sweep + decay * 6) * sr));
    var ph = 0, ph2 = 0;
    for (var i = 0; i < n; i++) {
      var t = i / sr;
      var k = Math.min(1, t / sweep);
      var f = f0 * Math.pow(f1 / f0, k);
      ph += 2 * Math.PI * f / sr; ph2 += 2 * Math.PI * f * 2.01 / sr;
      var env = (t < 0.003 ? t / 0.003 : 1) * Math.exp(-Math.max(0, t - sweep * 0.5) / decay);
      out[i0 + i] += (Math.sin(ph) + Math.sin(ph2) * (harm || 0)) * amp * env;
    }
  }

  // 짧은 다중 탭 에코 — "유리방" 질감
  function shimmer(out, sr, taps) {
    var src = new Float32Array(out);
    for (var k = 0; k < taps.length; k++) {
      var d = Math.floor(taps[k][0] * sr), g = taps[k][1];
      for (var i = d; i < out.length; i++) out[i] += src[i - d] * g;
    }
  }

  function fadeTail(out, sr, sec) {
    var n = Math.min(out.length, Math.floor(sec * sr));
    for (var i = 0; i < n; i++) out[out.length - 1 - i] *= i / n;
  }

  function normalize(out, peak) {
    var m = 0;
    for (var i = 0; i < out.length; i++) { var v = Math.abs(out[i]); if (v > m) m = v; }
    if (m > 0) { var g = peak / m; for (var j = 0; j < out.length; j++) out[j] *= g; }
  }

  var GLASS = [[1, 1, 0.07], [2.0, 0.32, 0.05], [2.76, 0.22, 0.035], [5.4, 0.07, 0.018]];
  var BELL = [[1, 1, 0.35], [2.0, 0.25, 0.22], [3.0, 0.14, 0.12], [4.2, 0.08, 0.08], [5.43, 0.05, 0.05]];
  var SOFT = [[1, 1, 0.16], [3.0, 0.18, 0.08], [4.2, 0.08, 0.05]];

  var RECIPES = {
    tap: { dur: 0.16, peak: 0.62, make: function (o, sr) {
      bell(o, sr, 0, 1318.5, 1, GLASS, 0.0012);
      noiseBurst(o, sr, 0, 0.25, 0.0018, true);
    } },
    flick: { dur: 0.32, peak: 0.6, make: function (o, sr) {
      chirp(o, sr, 0, 1050, 2900, 0.09, 0.8, 0.05, 0.25);
      noiseBurst(o, sr, 0, 0.18, 0.04, true);
      bell(o, sr, 0.05, 2637, 0.35, GLASS, 0.002);
      shimmer(o, sr, [[0.031, 0.22], [0.057, 0.14]]);
    } },
    holdStart: { dur: 0.3, peak: 0.5, make: function (o, sr) {
      bell(o, sr, 0, 987.77, 1, SOFT, 0.003);
      bell(o, sr, 0, 1975.5, 0.3, GLASS, 0.002);
    } },
    holdEnd: { dur: 0.42, peak: 0.55, make: function (o, sr) {
      bell(o, sr, 0, 1318.5, 0.8, SOFT, 0.002);
      bell(o, sr, 0.045, 1975.5, 0.8, SOFT, 0.002);
      shimmer(o, sr, [[0.037, 0.2], [0.061, 0.12]]);
    } },
    miss: { dur: 0.2, peak: 0.32, make: function (o, sr) {
      chirp(o, sr, 0, 330, 170, 0.08, 1, 0.04, 0);
      noiseBurst(o, sr, 0, 0.3, 0.025, false);
    } },
    uiMove: { dur: 0.1, peak: 0.35, make: function (o, sr) {
      bell(o, sr, 0, 2093, 1, [[1, 1, 0.025], [2.76, 0.2, 0.012]], 0.001);
    } },
    uiSelect: { dur: 0.45, peak: 0.5, make: function (o, sr) {
      bell(o, sr, 0, 1318.5, 0.9, SOFT, 0.002);
      bell(o, sr, 0.06, 1975.5, 1, SOFT, 0.002);
      shimmer(o, sr, [[0.043, 0.22], [0.071, 0.14]]);
    } },
    uiBack: { dur: 0.4, peak: 0.45, make: function (o, sr) {
      bell(o, sr, 0, 1567.98, 0.9, SOFT, 0.002);
      bell(o, sr, 0.06, 1046.5, 1, SOFT, 0.002);
      shimmer(o, sr, [[0.043, 0.18]]);
    } },
    start: { dur: 1.4, peak: 0.6, make: function (o, sr) {
      var ns = [1046.5, 1318.5, 1567.98, 2093, 2637];
      for (var i = 0; i < ns.length; i++) bell(o, sr, i * 0.065, ns[i], 0.75 + i * 0.05, BELL, 0.002);
      noiseBurst(o, sr, 0.3, 0.05, 0.25, true);
      shimmer(o, sr, [[0.047, 0.3], [0.083, 0.2], [0.131, 0.12]]);
    } },
    result: { dur: 2.4, peak: 0.6, make: function (o, sr) {
      var ns = [523.25, 659.25, 783.99, 1046.5, 1318.5];
      var LONG = [[1, 1, 0.9], [2.0, 0.3, 0.6], [3.0, 0.12, 0.35], [4.2, 0.06, 0.2]];
      for (var i = 0; i < ns.length; i++) bell(o, sr, i * 0.03, ns[i], 0.6, LONG, 0.02);
      shimmer(o, sr, [[0.053, 0.28], [0.097, 0.18], [0.151, 0.1]]);
    } },
    rankUp: { dur: 1.3, peak: 0.6, make: function (o, sr) {
      var ns = [1567.98, 1975.5, 2349.3, 2637, 3136, 3951];
      for (var i = 0; i < ns.length; i++) bell(o, sr, i * 0.042, ns[i], 0.7, BELL, 0.0015);
      for (var k = 0; k < 6; k++) noiseBurst(o, sr, 0.25 + k * 0.07, 0.06, 0.01, true);
      shimmer(o, sr, [[0.041, 0.3], [0.077, 0.2], [0.113, 0.12]]);
    } }
  };

  function buildSfx(ctx) {
    var sr = ctx.sampleRate;
    A._sfx = {};
    for (var name in RECIPES) {
      if (!Object.prototype.hasOwnProperty.call(RECIPES, name)) continue;
      var r = RECIPES[name];
      var len = Math.ceil(r.dur * sr);
      var data = new Float32Array(len);
      r.make(data, sr);
      fadeTail(data, sr, Math.min(0.04, r.dur * 0.25));
      normalize(data, r.peak);
      var buf = ctx.createBuffer(1, len, sr);
      if (buf.copyToChannel) buf.copyToChannel(data, 0);
      else buf.getChannelData(0).set(data);
      A._sfx[name] = buf;
    }
  }

  PB.Audio = A;
})();
