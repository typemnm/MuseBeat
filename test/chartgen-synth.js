'use strict';
// Synthetic test-signal generator for chartgen tests (Node).
// Every musical event start is recorded as a "true onset".

function rngFactory(seed) {
  var a = seed >>> 0;
  return function () {
    a = (a + 0x6D2B79F5) | 0;
    var t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function Track(sr, dur, seed) {
  this.sr = sr;
  this.dur = dur;
  this.x = new Float32Array(Math.round(sr * dur));
  this.onsets = [];
  this.rng = rngFactory(seed || 1);
  this.sustained = []; // {t, len}
}

Track.prototype.jit = function (t) { return t + (this.rng() - 0.5) * 0.006; };

Track.prototype.mark = function (t, kind) { this.onsets.push({ t: t, kind: kind }); };

// smooth release over the last 25% of an event buffer (avoids truncation clicks)
function tail(i, n) { var r = n * 0.25, k = n - i; return k < r ? k / r : 1; }

Track.prototype.kick = function (t, amp) {
  t = this.jit(t); this.mark(t, 'kick');
  var sr = this.sr, x = this.x, s0 = Math.round(t * sr), n = Math.round(0.6 * sr), ph = 0;
  for (var i = 0; i < n && s0 + i < x.length; i++) {
    if (s0 + i < 0) continue;
    var tt = i / sr;
    var f = 48 + 100 * Math.exp(-tt / 0.03);
    ph += 2 * Math.PI * f / sr;
    x[s0 + i] += tail(i, n) * amp * (Math.sin(ph) * Math.exp(-tt / 0.11) + 0.25 * (this.rng() * 2 - 1) * Math.exp(-tt / 0.004));
  }
};

Track.prototype.snare = function (t, amp) {
  t = this.jit(t); this.mark(t, 'snare');
  var sr = this.sr, x = this.x, s0 = Math.round(t * sr), n = Math.round(0.4 * sr), prev = 0;
  for (var i = 0; i < n && s0 + i < x.length; i++) {
    if (s0 + i < 0) continue;
    var tt = i / sr, nz = this.rng() * 2 - 1, hp = nz - prev; prev = nz;
    x[s0 + i] += tail(i, n) * amp * (0.55 * hp * Math.exp(-tt / 0.07) + 0.5 * Math.sin(2 * Math.PI * 185 * tt) * Math.exp(-tt / 0.04));
  }
};

Track.prototype.hat = function (t, amp) {
  t = this.jit(t); this.mark(t, 'hat');
  var sr = this.sr, x = this.x, s0 = Math.round(t * sr), n = Math.round(0.09 * sr), p1 = 0, p2 = 0;
  for (var i = 0; i < n && s0 + i < x.length; i++) {
    if (s0 + i < 0) continue;
    var tt = i / sr, nz = this.rng() * 2 - 1;
    var h1 = nz - p1; p1 = nz; var h2 = h1 - p2; p2 = h1;
    x[s0 + i] += tail(i, n) * amp * 0.5 * h2 * Math.exp(-tt / 0.018);
  }
};

// Harmonic tone. len = sounding length (s). attack in s.
Track.prototype.tone = function (t, freq, len, amp, attack, kind) {
  t = this.jit(t); this.mark(t, kind || 'tone');
  attack = attack || 0.005;
  if (len >= 0.6) this.sustained.push({ t: t, len: len });
  var sr = this.sr, x = this.x, s0 = Math.round(t * sr), rel = 0.04;
  var n = Math.round((len + rel) * sr), tau = len * 1.6 + 0.15;
  var w = 2 * Math.PI * freq / sr;
  for (var i = 0; i < n && s0 + i < x.length; i++) {
    if (s0 + i < 0) continue;
    var tt = i / sr;
    var env = tt < attack ? tt / attack : Math.exp(-(tt - attack) / tau);
    if (tt > len) env *= Math.max(0, 1 - (tt - len) / rel);
    var v = Math.sin(w * i) + 0.5 * Math.sin(2 * w * i) + 0.25 * Math.sin(3 * w * i);
    x[s0 + i] += amp * env * v * 0.6;
  }
};

Track.prototype.scale = function (from, to, g) {
  var a = Math.round(from * this.sr), b = Math.min(this.x.length, Math.round(to * this.sr));
  for (var i = a; i < b; i++) this.x[i] *= g;
};

Track.prototype.fade = function (from, to) {
  var a = Math.round(from * this.sr), b = Math.min(this.x.length, Math.round(to * this.sr));
  for (var i = a; i < this.x.length; i++) this.x[i] *= i < b ? 1 - (i - a) / (b - a) : 0;
};

Track.prototype.finish = function () {
  var peak = 0, i;
  for (i = 0; i < this.x.length; i++) if (Math.abs(this.x[i]) > peak) peak = Math.abs(this.x[i]);
  if (peak > 0) for (i = 0; i < this.x.length; i++) this.x[i] *= 0.9 / peak;
  this.onsets.sort(function (a, b) { return a.t - b.t; });
  return this;
};

var SCALE = [220, 246.94, 277.18, 329.63, 369.99, 440, 493.88, 554.37, 659.25, 739.99, 880];

// (a) 120 BPM drum pattern + melody with sustained notes
function trackA(sr, dur, seed) {
  var T = new Track(sr, dur || 90, seed || 11), bpm = 120, beat = 60 / bpm, t0 = 0.42;
  var bars = Math.floor((T.dur - t0 - 2) / (4 * beat));
  for (var b = 0; b < bars; b++) {
    for (var i = 0; i < 4; i++) {
      var t = t0 + (4 * b + i) * beat;
      if (i === 0 || i === 2) T.kick(t, 0.9);
      if (i === 1 || i === 3) T.snare(t, 0.6);
      T.hat(t, 0.22); T.hat(t + beat / 2, 0.14);
    }
    if (b % 2 === 1) T.kick(t0 + (4 * b + 2.5) * beat, 0.7);
    var ph = b % 4, base = t0 + 4 * b * beat;
    if (ph < 3) {
      var pos = 0;
      while (pos < 4) {
        var l = T.rng() < 0.6 ? 0.5 : 1;
        if (T.rng() < 0.85) T.tone(base + pos * beat, SCALE[3 + Math.floor(T.rng() * 7)], l * beat * 0.9, 0.35);
        pos += l;
      }
    } else {
      T.tone(base, SCALE[4 + Math.floor(T.rng() * 4)], beat * 0.9, 0.35);
      T.tone(base + beat, SCALE[4 + Math.floor(T.rng() * 4)], beat * 0.9, 0.35);
      T.tone(base + 2 * beat, SCALE[2 + Math.floor(T.rng() * 5)], 2 * beat * 0.95, 0.45);
    }
  }
  T.bpm = bpm; T.t0 = t0;
  return T.finish();
}

// (b) 174 BPM dense (drum & bass style)
function trackB(sr, dur, seed) {
  var T = new Track(sr, dur || 75, seed || 22), bpm = 174, beat = 60 / bpm, t0 = 0.25;
  var bars = Math.floor((T.dur - t0 - 2) / (4 * beat));
  for (var b = 0; b < bars; b++) {
    var base = t0 + 4 * b * beat;
    T.kick(base, 0.9); T.kick(base + 2.5 * beat, 0.8);
    T.snare(base + beat, 0.75); T.snare(base + 3 * beat, 0.75);
    for (var e = 0; e < 8; e++) T.hat(base + e * beat / 2, e % 2 ? 0.13 : 0.2);
    for (var s = 0; s < 16; s++) {
      if (s % 2 === 1 && T.rng() < 0.3) T.snare(base + s * beat / 4, 0.18);
    }
    if (b % 2 === 0) {
      T.tone(base, SCALE[1 + Math.floor(T.rng() * 3)], 4 * beat * 0.95, 0.4);
    } else {
      for (var m = 0; m < 8; m++) if (T.rng() < 0.7) T.tone(base + m * beat / 2, SCALE[5 + Math.floor(T.rng() * 6)], beat * 0.4, 0.25);
    }
  }
  T.bpm = bpm; T.t0 = t0;
  return T.finish();
}

// (c) 87 BPM sparse with long sustained tones
function trackC(sr, dur, seed) {
  var T = new Track(sr, dur || 90, seed || 33), bpm = 87, beat = 60 / bpm, t0 = 0.8;
  var bars = Math.floor((T.dur - t0 - 3) / (4 * beat));
  for (var b = 0; b < bars; b++) {
    var base = t0 + 4 * b * beat;
    T.kick(base, 0.9); T.kick(base + 2 * beat, 0.8);
    T.snare(base + beat, 0.5); T.snare(base + 3 * beat, 0.5);
    for (var i = 0; i < 4; i++) T.hat(base + i * beat, 0.12);
    T.tone(base, SCALE[Math.floor(T.rng() * 5)], 3 * beat * 0.95, 0.4, 0.01);
    if (b % 2 === 1) T.tone(base + 3 * beat, SCALE[5 + Math.floor(T.rng() * 5)], beat * 0.8, 0.3);
  }
  T.bpm = bpm; T.t0 = t0;
  return T.finish();
}

// (d) silent intro + quiet breakdown, 128 BPM
function trackD(sr, dur, seed) {
  var T = new Track(sr, dur || 100, seed || 44), bpm = 128, beat = 60 / bpm, t0 = 8.13;
  var bars = Math.floor((95 - t0) / (4 * beat));
  var bdStart = 40, bdEnd = 56;
  for (var b = 0; b < bars; b++) {
    var base = t0 + 4 * b * beat;
    var quiet = base >= bdStart - 0.01 && base < bdEnd;
    for (var i = 0; i < 4; i++) {
      var t = base + i * beat;
      if (!quiet) {
        T.kick(t, 0.9);
        if (i === 1 || i === 3) T.snare(t, 0.6);
        T.hat(t + beat / 2, 0.2);
      } else {
        T.hat(t, 0.1);
      }
    }
    if (b % 2 === 0) T.tone(base, SCALE[Math.floor(T.rng() * 4)], 4 * beat * 0.95, quiet ? 0.3 : 0.35, 0.01);
    for (var m = 0; m < 4; m++) {
      if (T.rng() < (quiet ? 0.5 : 0.7)) T.tone(base + m * beat + (b % 2) * beat / 2 * (m === 3 ? 1 : 0), SCALE[5 + Math.floor(T.rng() * 6)], beat * 0.45, 0.25);
    }
  }
  T.scale(bdStart - 0.02, bdEnd - 0.02, 0.1); // -20 dB breakdown
  T.fade(95, 98);
  T.bpm = bpm; T.t0 = t0; T.breakdown = [bdStart, bdEnd]; T.musicStart = t0;
  T.finish();
  // drop onsets that are inaudible after fade
  T.onsets = T.onsets.filter(function (o) { return o.t < 97; });
  return T;
}

module.exports = { Track: Track, trackA: trackA, trackB: trackB, trackC: trackC, trackD: trackD, rngFactory: rngFactory };
