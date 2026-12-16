typeof window !== 'undefined' && (window.PB = window.PB || {});
/*
 * PRISMA BEAT — ChartGenCore
 * Pure, DOM-free audio analysis + chart generation.
 *
 * Everything lives inside chartGenCoreFactory() so that the whole module can be
 * re-created from source (factory.toString()) inside a Blob Web Worker, also
 * when all scripts are inlined into a single HTML file. The factory must NOT
 * reference any outer-scope variable.
 */
(function () {
  'use strict';

  function chartGenCoreFactory() {
    'use strict';

    // ------------------------------------------------------------------
    // Constants
    // ------------------------------------------------------------------
    var SR = 22050;          // analysis sample rate
    var FFT_N = 1024;        // STFT window
    var HOP = 256;           // STFT hop (~11.6 ms)
    var LAMBDA = 500;        // log compression
    var ONSET_LAT = 0.0;     // onset time calibration (s), see test/chartgen-test.js
    var LEAD_IN = 1.5;       // no notes before this time
    var VERSION = '1.0.0';

    var DIFFS = ['easy', 'normal', 'hard', 'expert'];
    var DIFF_LABEL = { easy: 'EASY', normal: 'NORMAL', hard: 'HARD', expert: 'EXPERT' };

    // metric: weights for [beat, 8th, (16th), raw]
    var CFG = {
      easy: {
        div: 2, density: [1.3, 1.8], jack: 0.45, minGap: 0.30, cap2s: 5,
        chordFrac: 0, chordMax: 0, chordGap: 99, holdFrac: 0.10, flickFrac: 0.015,
        level: [5, 9], levelM: [1.1, 2.7], metric: [1.0, 0.62, 0.36]
      },
      normal: {
        div: 2, density: [2.2, 3.0], jack: 0.30, minGap: 0.17, cap2s: 8,
        chordFrac: 0.05, chordMax: 0.16, chordGap: 0.27, holdFrac: 0.11, flickFrac: 0.07, handRun: 4,
        level: [10, 15], levelM: [2.0, 4.3], metric: [1.0, 0.8, 0.5]
      },
      hard: {
        div: 4, density: [3.5, 4.5], jack: 0.20, minGap: 0.11, cap2s: 13,
        chordFrac: 0.08, chordMax: 0.24, chordGap: 0.16, holdFrac: 0.11, flickFrac: 0.07, handRun: 3,
        level: [16, 22], levelM: [3.3, 6.6], metric: [1.0, 0.82, 0.62, 0.55]
      },
      expert: {
        div: 4, density: [5.0, 6.5], jack: 0.16, minGap: 0.075, cap2s: 18,
        chordFrac: 0.12, chordMax: 0.34, chordGap: 0.11, holdFrac: 0.11, flickFrac: 0.07, handRun: 3,
        level: [23, 30], levelM: [4.8, 9.6], metric: [1.0, 0.86, 0.68, 0.58]
      }
    };

    // ------------------------------------------------------------------
    // Small utilities
    // ------------------------------------------------------------------
    function clamp(x, a, b) { return x < a ? a : x > b ? b : x; }
    function hand(l) { return l < 3 ? 0 : 1; }

    function mulberry32(seed) {
      var a = seed >>> 0;
      return function () {
        a = (a + 0x6D2B79F5) | 0;
        var t = Math.imul(a ^ (a >>> 15), 1 | a);
        t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
        return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
      };
    }

    function hashInts(arr) {
      var h = 2166136261 >>> 0;
      for (var i = 0; i < arr.length; i++) {
        h ^= (arr[i] | 0);
        h = Math.imul(h, 16777619) >>> 0;
      }
      return h >>> 0;
    }

    function percentile(arr, p, from, to) {
      from = from || 0;
      to = to === undefined ? arr.length : to;
      var n = to - from;
      if (n <= 0) return 0;
      var a = new Float64Array(n);
      for (var i = 0; i < n; i++) a[i] = arr[from + i];
      a.sort();
      return a[clamp(Math.floor(p * (n - 1)), 0, n - 1)];
    }

    function percentileOf(list, p) {
      if (!list.length) return 0;
      var a = Float64Array.from(list);
      a.sort();
      return a[clamp(Math.floor(p * (a.length - 1)), 0, a.length - 1)];
    }

    function interp(arr, x) {
      if (x <= 0) return arr[0];
      var i = Math.floor(x);
      if (i >= arr.length - 1) return arr[arr.length - 1];
      var f = x - i;
      return arr[i] * (1 - f) + arr[i + 1] * f;
    }

    function lowerBound(arr, x) {
      var lo = 0, hi = arr.length;
      while (lo < hi) {
        var mid = (lo + hi) >> 1;
        if (arr[mid] < x) lo = mid + 1; else hi = mid;
      }
      return lo;
    }

    function popcount(v) {
      v = v - ((v >>> 1) & 0x55555555);
      v = (v & 0x33333333) + ((v >>> 2) & 0x33333333);
      return (((v + (v >>> 4)) & 0x0F0F0F0F) * 0x01010101) >>> 24;
    }

    function round4(x) { return Math.round(x * 10000) / 10000; }

    // ------------------------------------------------------------------
    // FFT (iterative radix-2, in place, forward)
    // ------------------------------------------------------------------
    function makeFFT(n) {
      var levels = 0;
      while ((1 << levels) < n) levels++;
      if ((1 << levels) !== n) throw new Error('FFT size must be power of 2');
      var rev = new Uint32Array(n);
      for (var i = 0; i < n; i++) {
        var r = 0, x = i;
        for (var b = 0; b < levels; b++) { r = (r << 1) | (x & 1); x >>>= 1; }
        rev[i] = r;
      }
      var cs = new Float64Array(n >> 1), sn = new Float64Array(n >> 1);
      for (i = 0; i < (n >> 1); i++) {
        cs[i] = Math.cos(2 * Math.PI * i / n);
        sn[i] = Math.sin(2 * Math.PI * i / n);
      }
      return function fft(re, im) {
        var i, j, t;
        for (i = 0; i < n; i++) {
          j = rev[i];
          if (j > i) {
            t = re[i]; re[i] = re[j]; re[j] = t;
            t = im[i]; im[i] = im[j]; im[j] = t;
          }
        }
        for (var size = 2; size <= n; size <<= 1) {
          var hs = size >> 1, step = n / size;
          for (var s = 0; s < n; s += size) {
            for (j = s, t = 0; j < s + hs; j++, t += step) {
              var l = j + hs;
              var c = cs[t], si = sn[t];
              var tre = re[l] * c + im[l] * si;
              var tim = im[l] * c - re[l] * si;
              re[l] = re[j] - tre; im[l] = im[j] - tim;
              re[j] += tre; im[j] += tim;
            }
          }
        }
      };
    }

    // ------------------------------------------------------------------
    // Resampling (anti-aliased for downsampling: 4th-order Butterworth LP
    // run forward, then linear interpolation)
    // ------------------------------------------------------------------
    function biquadLP(x, fc, sr) {
      var w0 = 2 * Math.PI * fc / sr, cw = Math.cos(w0), sw = Math.sin(w0);
      var out = new Float32Array(x.length);
      var qs = [0.5411961, 1.3065630]; // 4th order Butterworth sections
      var src = x;
      for (var q = 0; q < 2; q++) {
        var alpha = sw / (2 * qs[q]);
        var a0 = 1 + alpha;
        var b0 = (1 - cw) / 2 / a0, b1 = (1 - cw) / a0, b2 = b0;
        var a1 = -2 * cw / a0, a2 = (1 - alpha) / a0;
        var x1 = 0, x2 = 0, y1 = 0, y2 = 0;
        for (var i = 0; i < src.length; i++) {
          var xi = src[i];
          var y = b0 * xi + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
          x2 = x1; x1 = xi; y2 = y1; y1 = y;
          out[i] = y;
        }
        src = out;
      }
      return out;
    }

    function resample(x, srIn, srOut) {
      srOut = srOut || SR;
      if (Math.abs(srIn - srOut) < 0.5) return x;
      var src = x;
      if (srOut < srIn) src = biquadLP(x, srOut * 0.45, srIn);
      var ratio = srIn / srOut;
      var nOut = Math.max(1, Math.floor(x.length / ratio));
      var out = new Float32Array(nOut);
      for (var i = 0; i < nOut; i++) {
        var p = i * ratio, k = Math.floor(p), f = p - k;
        var a = src[k], b = k + 1 < src.length ? src[k + 1] : a;
        out[i] = a + (b - a) * f;
      }
      return out;
    }

    // ------------------------------------------------------------------
    // STFT features (generator: yields progress)
    // ------------------------------------------------------------------
    function* stftFeatures(x, sr, prog0, prog1) {
      var N = FFT_N, HALF = N >> 1, len = x.length;
      var fps = sr / HOP;
      var nF = Math.floor(len / HOP) + 1;
      var fft = makeFFT(N);
      var win = new Float64Array(N);
      for (var i = 0; i < N; i++) win[i] = 0.5 - 0.5 * Math.cos(2 * Math.PI * i / N);
      var magScale = 2 / (N / 2);
      var binHz = sr / N;

      // onset sub-bands: low | 3x mid | 2x high
      var FB_HZ = [40, 200, 500, 1200, 2500, 5000, 10000];
      var NFB = FB_HZ.length - 1;
      var fbEdge = [];
      for (var q0 = 0; q0 < FB_HZ.length; q0++) fbEdge.push(Math.min(HALF, Math.max(1, Math.round(FB_HZ[q0] / binHz))));
      var bLo0 = fbEdge[0], bHi1 = fbEdge[NFB];
      var fbOf = new Int8Array(HALF + 1).fill(-1);
      for (q0 = 0; q0 < NFB; q0++) for (var kk = fbEdge[q0]; kk < fbEdge[q0 + 1]; kk++) fbOf[kk] = q0;
      var fbCount = [];
      for (q0 = 0; q0 < NFB; q0++) fbCount.push(fbEdge[q0 + 1] - fbEdge[q0]);

      // log-spaced bands 50 Hz .. 10 kHz (deduplicated to >= 1 bin each)
      var edges = [];
      var NBT = 36;
      for (var b = 0; b <= NBT; b++) {
        var f = 50 * Math.pow(10000 / 50, b / NBT);
        var bin = Math.round(f / binHz);
        if (!edges.length || bin > edges[edges.length - 1]) edges.push(bin);
      }
      var NB = edges.length - 1;
      var bandHz = new Float32Array(NB);
      for (b = 0; b < NB; b++) bandHz[b] = Math.sqrt(Math.max(1, edges[b]) * edges[b + 1]) * binHz;

      var bandE = new Float32Array(nF * NB);
      var fluxB = new Float32Array(nF * NFB);
      var fsum = new Float64Array(NFB);
      var level = new Float32Array(nF), cent = new Float32Array(nF);

      var re = new Float64Array(N), im = new Float64Array(N);
      var mag = new Float64Array(HALF + 1);
      var Lc = new Float32Array(HALF + 1), Lm1 = new Float32Array(HALF + 1), Lm2 = new Float32Array(HALF + 1);

      function fill(buf, n) {
        var start = n * HOP - HALF;
        if (start >= 0 && start + N <= len) {
          for (var i = 0; i < N; i++) buf[i] = x[start + i] * win[i];
        } else {
          for (var j = 0; j < N; j++) {
            var idx = start + j;
            buf[j] = (idx >= 0 && idx < len) ? x[idx] * win[j] : 0;
          }
        }
      }

      function processFrame(fn) {
        var k, e = 0, cw = 0, cs = 0;
        for (k = 1; k <= bHi1; k++) {
          var m = mag[k];
          e += m * m;
          if (k >= bLo0) { cw += k * m; cs += m; }
        }
        level[fn] = 10 * Math.log(e + 1e-12) / Math.LN10;
        cent[fn] = cs > 1e-9 ? Math.log(cw / cs * binHz) / Math.LN2 : 0;
        for (k = 0; k <= HALF; k++) Lc[k] = Math.log(1 + LAMBDA * mag[k]);
        if (fn >= 2) {
          var d, ref, q;
          for (q = 0; q < NFB; q++) fsum[q] = 0;
          for (k = bLo0; k < bHi1; k++) {
            ref = Lm2[k];
            if (Lm2[k - 1] > ref) ref = Lm2[k - 1];
            if (Lm2[k + 1] > ref) ref = Lm2[k + 1];
            d = Lc[k] - ref;
            if (d > 0) fsum[fbOf[k]] += d;
          }
          for (q = 0; q < NFB; q++) fluxB[fn * NFB + q] = fsum[q] / fbCount[q];
        }
        var base = fn * NB;
        for (var bb = 0; bb < NB; bb++) {
          var s = 0;
          for (k = edges[bb]; k < edges[bb + 1]; k++) s += mag[k] * mag[k];
          bandE[base + bb] = s;
        }
        var tmp = Lm2; Lm2 = Lm1; Lm1 = Lc; Lc = tmp;
      }

      for (var n = 0; n < nF; n += 2) {
        fill(re, n);
        if (n + 1 < nF) fill(im, n + 1); else im.fill(0);
        fft(re, im);
        for (var pass = 0; pass < 2; pass++) {
          var fn = n + pass;
          if (fn >= nF) break;
          for (var k = 0; k <= HALF; k++) {
            var nk = (N - k) & (N - 1);
            var ar, ai;
            if (pass === 0) { ar = re[k] + re[nk]; ai = im[k] - im[nk]; }
            else { ar = im[k] + im[nk]; ai = re[nk] - re[k]; }
            mag[k] = 0.5 * Math.sqrt(ar * ar + ai * ai) * magScale;
          }
          processFrame(fn);
        }
        if ((n & 511) === 0) yield prog0 + (prog1 - prog0) * (n / nF);
      }

      return {
        n: nF, fps: fps, sr: sr, NB: NB, bandE: bandE, bandHz: bandHz,
        NFB: NFB, fluxB: fluxB, level: level, cent: cent
      };
    }

    // ------------------------------------------------------------------
    // Onset detection: multi-band spectral flux + adaptive peak picking
    // ------------------------------------------------------------------
    function detectOnsets(F) {
      var n = F.n, fps = F.fps, i;
      var refDb = percentile(F.level, 0.95);
      var silDb = Math.max(refDb - 50, -100);
      var active = new Uint8Array(n);
      var firstActive = -1, lastActive = -1;
      for (i = 0; i < n; i++) {
        if (F.level[i] > silDb) { active[i] = 1; if (firstActive < 0) firstActive = i; lastActive = i; }
      }
      // per-band normalisation (robust high percentile of active frames, clamped
      // so that near-empty bands do not amplify noise)
      var NFB = F.NFB, fb = F.fluxB, b;
      var sc = new Float64Array(NFB), scMax = 1e-9;
      for (b = 0; b < NFB; b++) {
        var bv = [];
        for (i = 0; i < n; i++) if (active[i]) bv.push(fb[i * NFB + b]);
        sc[b] = percentileOf(bv, 0.97);
        if (sc[b] > scMax) scMax = sc[b];
      }
      for (b = 0; b < NFB; b++) sc[b] = Math.max(sc[b], 0.2 * scMax);
      // normalised band fluxes -> low / mid / high features + combined ODF
      var nL = new Float32Array(n), nM = new Float32Array(n), nH = new Float32Array(n);
      var o = new Float32Array(n);
      for (i = 0; i < n; i++) {
        if (!(active[i] || (i > 0 && active[i - 1]) || (i + 1 < n && active[i + 1]))) continue;
        var mx = 0, sm = 0;
        for (b = 0; b < NFB; b++) {
          var v0 = fb[i * NFB + b] / sc[b];
          sm += v0;
          if (v0 > mx) mx = v0;
          if (b === 0) nL[i] = v0;
          else if (b <= 3) { if (v0 > nM[i]) nM[i] = v0; }
          else if (v0 > nH[i]) nH[i] = v0;
        }
        o[i] = 0.5 * mx + 0.5 * sm / NFB;
      }
      // normalise by a high percentile of active frames
      var vals = [];
      for (i = 0; i < n; i++) if (active[i]) vals.push(o[i]);
      var norm = percentileOf(vals, 0.98) || 1e-9;
      for (i = 0; i < n; i++) o[i] /= norm;

      // prefix sum for local mean
      var ps = new Float64Array(n + 1);
      for (i = 0; i < n; i++) ps[i + 1] = ps[i] + o[i];
      var PRE = Math.round(0.14 * fps), POST = Math.round(0.07 * fps), W = 3;
      var DELTA = 0.07, FLOOR = 0.07;
      var onsets = [];
      for (i = 2; i < n - 1; i++) {
        if (!active[i] && !(i + 1 < n && active[i + 1])) continue;
        var v = o[i];
        if (v < FLOOR) continue;
        var isMax = true;
        for (var j = Math.max(0, i - W); j <= Math.min(n - 1, i + W); j++) {
          if (o[j] > v || (o[j] === v && j < i)) { isMax = false; break; }
        }
        if (!isMax) continue;
        var a0 = Math.max(0, i - PRE), a1 = Math.min(n, i + POST + 1);
        var mean = (ps[a1] - ps[a0]) / (a1 - a0);
        if (v < mean + DELTA) continue;
        // sub-frame refinement (parabolic)
        var ym = o[i - 1], yp = o[i + 1];
        var den = ym - 2 * v + yp;
        var dx = den < 0 ? clamp(0.5 * (ym - yp) / den, -0.5, 0.5) : 0;
        var lv = -200;
        for (j = i; j <= Math.min(n - 1, i + 3); j++) if (F.level[j] > lv) lv = F.level[j];
        var loudW = clamp(Math.pow(10, (lv - refDb) / 40), 0.05, 1.3);
        var lf = 0, mf = 0, hf = 0;
        for (j = Math.max(0, i - 1); j <= Math.min(n - 1, i + 1); j++) {
          if (nL[j] > lf) lf = nL[j];
          if (nM[j] > mf) mf = nM[j];
          if (nH[j] > hf) hf = nH[j];
        }
        var cen = 0, cc = 0;
        for (j = i; j <= Math.min(n - 1, i + 3); j++) { cen += F.cent[j]; cc++; }
        onsets.push({
          idx: i, t: (i + dx) / fps + ONSET_LAT, o: v,
          strength: Math.max(0.01, v - 0.5 * mean) * loudW,
          loud: lv - refDb, lowF: lf, midF: mf, highF: hf, cent: cen / cc,
          nb0: 0, nb1: 0, nbCount: 0, pitchVal: 0, sus8: 0, sus12: 0
        });
      }
      // enforce minimum distance (keep stronger)
      var minD = 0.045, out = [];
      for (i = 0; i < onsets.length; i++) {
        var on = onsets[i];
        if (out.length && on.t - out[out.length - 1].t < minD) {
          if (on.strength > out[out.length - 1].strength) out[out.length - 1] = on;
        } else out.push(on);
      }
      return {
        onsets: out, odf: o, active: active, refDb: refDb,
        firstActive: firstActive < 0 ? 0 : firstActive / fps,
        lastActive: lastActive < 0 ? 0 : lastActive / fps,
        lowFlux: nL
      };
    }

    // ------------------------------------------------------------------
    // Sustain / pitch features per onset (band-energy tracking)
    // ------------------------------------------------------------------
    function analyzeSustain(F, onsets) {
      var NB = F.NB, E = F.bandE, fps = F.fps, n = F.n;
      var loB = 0, hiB = NB - 1;
      while (loB < NB - 1 && F.bandHz[loB] < 60) loB++;
      while (hiB > 0 && F.bandHz[hiB] > 5000) hiB--;
      var post = new Float64Array(NB);
      var i, b, j;
      for (var oi = 0; oi < onsets.length; oi++) {
        var on = onsets[oi];
        var i0 = on.idx, pre = Math.max(0, i0 - 3);
        var maxPost = 0;
        for (b = 0; b < NB; b++) {
          var m = 0;
          for (i = i0; i <= Math.min(n - 1, i0 + 3); i++) if (E[i * NB + b] > m) m = E[i * NB + b];
          post[b] = m;
          if (m > maxPost) maxPost = m;
        }
        var nb0 = 0, nb1 = 0, cnt = 0, wsum = 0, wb = 0;
        var bands = [];
        for (b = loB; b <= hiB; b++) {
          if (post[b] > 4 * (E[pre * NB + b] + 1e-10) && post[b] > maxPost * 3e-4) {
            bands.push(b);
            if (b < 30) nb0 |= (1 << b); else nb1 |= (1 << (b - 30));
            cnt++;
            wsum += post[b]; wb += post[b] * b;
          }
        }
        on.nb0 = nb0; on.nb1 = nb1; on.nbCount = cnt;
        on.bands = bands;
        on.pitchVal = cnt ? wb / wsum : -1;
      }
      // per-band list of re-attack frames (onsets that bring new energy into the band)
      var reattack = [];
      for (b = 0; b < NB; b++) reattack.push([]);
      for (oi = 0; oi < onsets.length; oi++) {
        on = onsets[oi];
        for (b = 0; b < on.bands.length; b++) reattack[on.bands[b]].push(oi);
      }
      var ptr = new Int32Array(NB);
      var maxLen = Math.round(4.3 * fps);
      var postA = Math.round(0.08 * fps);
      // sustain tracking: each significant new band is followed until it decays
      // (-8 / -12 dB from its own peak) or is re-attacked by a later onset.
      for (oi = 0; oi < onsets.length; oi++) {
        on = onsets[oi];
        on.sus8 = 0; on.sus12 = 0;
        if (!on.nbCount) continue;
        var bl = on.bands, bandPk = 0;
        for (j = 0; j < bl.length; j++) {
          var mm = 0;
          for (i = on.idx; i <= Math.min(n - 1, on.idx + 4); i++) if (E[i * NB + bl[j]] > mm) mm = E[i * NB + bl[j]];
          if (mm > bandPk) bandPk = mm;
        }
        var best8 = 0, best12 = 0;
        for (j = 0; j < bl.length; j++) {
          b = bl[j];
          var pk0 = 0;
          for (i = on.idx; i <= Math.min(n - 1, on.idx + 4); i++) if (E[i * NB + b] > pk0) pk0 = E[i * NB + b];
          if (pk0 < 0.02 * bandPk) continue;
          // reference level after the attack transient (~70-95 ms)
          var pk = Math.min(n - 1, on.idx + postA), ref = 0;
          for (i = on.idx + postA - 1; i <= Math.min(n - 1, on.idx + postA + 1); i++) if (E[i * NB + b] > ref) ref = E[i * NB + b];
          if (ref < 0.1 * pk0) continue;
          // next re-attack of this band by a reasonably strong onset
          var ra = reattack[b], p = ptr[b];
          while (p < ra.length && ra[p] <= oi) p++;
          ptr[b] = p;
          var stopRe = n;
          for (var q = p; q < ra.length; q++) {
            if (onsets[ra[q]].strength >= 0.25 * on.strength) { stopRe = onsets[ra[q]].idx; break; }
          }
          var thr8 = ref * 0.158, thr12 = ref * 0.063;
          var end8 = -1, end12 = -1, stop = Math.min(n - 1, on.idx + maxLen, stopRe - 1);
          for (i = pk + 1; i <= stop; i++) {
            var s = E[i * NB + b];
            if (end8 < 0 && s < thr8) end8 = i;
            if (s < thr12) { end12 = i; break; }
          }
          if (end12 < 0) end12 = Math.min(i, stop + 1);
          if (end8 < 0) end8 = end12;
          var s8 = (end8 - on.idx) / fps, s12 = (end12 - on.idx) / fps;
          if (s8 > best8) best8 = s8;
          if (s12 > best12) best12 = s12;
        }
        on.sus8 = best8; on.sus12 = best12;
      }
      // pitch value: new-band centre, or centroid mapped onto band index scale
      var cents = [];
      for (oi = 0; oi < onsets.length; oi++) {
        on = onsets[oi];
        if (on.pitchVal < 0) {
          var hz = Math.pow(2, on.cent);
          var bi = 0;
          while (bi < NB - 1 && F.bandHz[bi] < hz) bi++;
          on.pitchVal = bi;
        }
        cents.push(on.pitchVal);
      }
      // percentile rank -> pitch in [0,1]
      var order = cents.map(function (v, k) { return k; }).sort(function (a, c) { return cents[a] - cents[c] || a - c; });
      for (i = 0; i < order.length; i++) onsets[order[i]].pitch = order.length > 1 ? i / (order.length - 1) : 0.5;
      // tie handling: equal values get equal pitch
      for (i = 1; i < order.length; i++) {
        if (cents[order[i]] === cents[order[i - 1]]) onsets[order[i]].pitch = onsets[order[i - 1]].pitch;
      }
      for (oi = 0; oi < onsets.length; oi++) delete onsets[oi].bands;
    }

    // ------------------------------------------------------------------
    // Tempo + beat phase
    // ------------------------------------------------------------------
    function smoothArr(a, sigma) {
      var r = Math.ceil(sigma * 3), ker = [], s = 0, i, k;
      for (k = -r; k <= r; k++) { var v = Math.exp(-0.5 * k * k / (sigma * sigma)); ker.push(v); s += v; }
      for (k = 0; k < ker.length; k++) ker[k] /= s;
      var out = new Float32Array(a.length);
      for (i = 0; i < a.length; i++) {
        var acc = 0;
        for (k = -r; k <= r; k++) {
          var j = i + k;
          if (j >= 0 && j < a.length) acc += a[j] * ker[k + r];
        }
        out[i] = acc;
      }
      return out;
    }

    function combMean(d, P, ph) {
      var s = 0, c = 0;
      for (var x = ph; x < d.length - 1; x += P) { s += interp(d, x); c++; }
      return c ? s / c : 0;
    }

    function bestPhase(d, P, step) {
      var best = -1, bp = 0;
      for (var ph = 0; ph < P; ph += step) {
        var v = combMean(d, P, ph);
        if (v > best) { best = v; bp = ph; }
      }
      return { phase: bp, val: best };
    }

    function estimateTempo(F, O) {
      var o = O.odf, n = F.n, fps = F.fps, i, L;
      var res = { bpm: 120, period: 0.5, phase: 0, candidates: [], rTest: null, fitCount: 0 };
      if (n < fps * 3) return res;
      // detrend + half-wave rectify
      var W = Math.round(fps * 0.4);
      var ps = new Float64Array(n + 1);
      for (i = 0; i < n; i++) ps[i + 1] = ps[i] + o[i];
      var d = new Float32Array(n);
      for (i = 0; i < n; i++) {
        var a0 = Math.max(0, i - W), a1 = Math.min(n, i + W + 1);
        var v = o[i] - (ps[a1] - ps[a0]) / (a1 - a0);
        d[i] = v > 0 ? v : 0;
      }
      // autocorrelation
      var Lmax = Math.min(n - 2, Math.ceil(fps * 4 * 60 / 68) + 4);
      var acf = new Float64Array(Lmax + 2);
      for (L = 1; L <= Lmax; L++) {
        var s = 0;
        for (i = 0; i + L < n; i++) s += d[i] * d[i + L];
        acf[L] = s / (n - L);
      }
      var ds = smoothArr(d, 1.2);
      // harmonic-sum tempo salience over 70..200 BPM with mild log-gaussian prior
      var wts = [1.0, 0.6, 0.4, 0.3];
      var best = -1, bestB = 120, scores = [];
      for (var bq = 700; bq < 2000; bq++) {
        var bpm = bq / 10;
        var P = 60 * fps / bpm;
        var sc = 0;
        for (var k = 1; k <= 4; k++) if (k * P < Lmax) sc += wts[k - 1] * interp(acf, k * P);
        var lg = Math.log(bpm / 120) / Math.LN2;
        sc *= Math.exp(-0.5 * lg * lg);
        scores.push(sc);
        if (sc > best) { best = sc; bestB = bpm; }
      }
      // candidate list (local maxima) for debugging
      for (i = 1; i < scores.length - 1; i++) {
        if (scores[i] >= scores[i - 1] && scores[i] > scores[i + 1]) res.candidates.push({ bpm: 70 + i / 10, s: scores[i] });
      }
      res.candidates.sort(function (a, b) { return b.s - a.s; });
      res.candidates = res.candidates.slice(0, 6);

      // octave check between b and 2b when both lie in range
      function octaveTest(lo) {
        var Pl = 60 * fps / lo;
        var bp = bestPhase(ds, Pl, 0.5);
        var off = combMean(ds, Pl, (bp.phase + Pl / 2) % Pl);
        return bp.val > 1e-12 ? off / bp.val : 0;
      }
      var chosen = bestB;
      if (bestB * 2 < 200) {
        var r = octaveTest(bestB);
        res.rTest = { lo: bestB, hi: bestB * 2, r: r };
        if (r >= 0.5) chosen = bestB * 2;
      } else if (bestB / 2 >= 70) {
        var r2 = octaveTest(bestB / 2);
        res.rTest = { lo: bestB / 2, hi: bestB, r: r2 };
        if (r2 < 0.5) chosen = bestB / 2;
      }
      res.ds = ds;
      fitBeats(res, ds, fps, O.onsets, chosen, null);
      return res;
    }

    // Phase estimate (comb filter) for a fixed tempo, then least-squares
    // refinement of period and phase on strong on-beat onsets. band {lo, hi}
    // (seconds per beat), if given, bounds the refined period.
    function fitBeats(res, ds, fps, ons, bpm, band) {
      var Pf = 60 * fps / bpm;
      var ph = bestPhase(ds, Pf, 0.25).phase;
      var T = Pf / fps, a = ph / fps + ONSET_LAT, i;
      var sth = percentileOf(ons.map(function (q) { return q.strength; }), 0.4);
      var tols = [0.2, 0.14, 0.1, 0.08];
      for (var it = 0; it < tols.length; it++) {
        var Sw = 0, Sk = 0, St = 0, Skk = 0, Skt = 0, cnt = 0;
        var kref = Math.round((ons.length ? ons[Math.floor(ons.length / 2)].t - a : 0) / T);
        for (i = 0; i < ons.length; i++) {
          var on = ons[i];
          if (on.strength < sth) continue;
          var kk = Math.round((on.t - a) / T);
          var rr = on.t - a - kk * T;
          if (Math.abs(rr) > tols[it] * T) continue;
          var w = on.strength;
          var kc = kk - kref;
          Sw += w; Sk += w * kc; St += w * on.t; Skk += w * kc * kc; Skt += w * kc * on.t; cnt++;
        }
        if (cnt < 8) break;
        var den = Sw * Skk - Sk * Sk;
        if (Math.abs(den) < 1e-12) break;
        var T2 = (Sw * Skt - Sk * St) / den;
        if (!(Math.abs(T2 / T - 1) < 0.03)) break;
        if (band) T2 = clamp(T2, band.lo, band.hi);
        var a2 = (St - T2 * Sk) / Sw - kref * T2;
        T = T2; a = a2; res.fitCount = cnt;
      }
      res.period = T;
      res.bpm = 60 / T;
      res.phase = a;
      return res;
    }

    // Manual tempo: keep the requested tempo (no octave normalisation / test),
    // estimate only the phase and allow a small (<= 0.5 %) period refinement.
    function overrideTempo(auto, F, O, bpm) {
      var res = { bpm: bpm, period: 60 / bpm, phase: 0, candidates: auto.candidates, rTest: null, fitCount: 0, manual: true };
      if (!auto.ds) return res;
      res.ds = auto.ds;
      // coarse period search within the allowed band (rounded user input):
      // comb-filter salience of the smoothed ODF; visiting offsets 0, -1, +1,
      // -2, ... with a strict '>' keeps ties closest to the request
      var fps = F.fps, bestV = -1, bestB = bpm;
      for (var s = 0; s <= 20; s++) {
        var b = bpm * (1 + 0.00045 * ((s & 1) ? -(s + 1) / 2 : s / 2));
        var v = bestPhase(auto.ds, 60 * fps / b, 0.5).val;
        if (v > bestV) { bestV = v; bestB = b; }
      }
      return fitBeats(res, auto.ds, fps, O.onsets, bestB, { lo: 60 / (bpm * 1.005), hi: 60 / (bpm * 0.995) });
    }

    function manualBpm(v) {
      return (typeof v === 'number' && isFinite(v) && v >= 40 && v <= 300) ? v : null;
    }

    // ------------------------------------------------------------------
    // Beat grid (constant tempo + optional smooth local phase correction)
    // ------------------------------------------------------------------
    function makeGrid(tempo, onsets, duration) {
      var T = tempo.period, a = tempo.phase;
      var k0 = Math.floor((0 - a) / T) - 2;
      var k1 = Math.ceil((duration - a) / T) + 2;
      var nb = k1 - k0 + 1;
      var corr = new Float64Array(nb);
      // local residuals of strong on-beat onsets
      var sth = percentileOf(onsets.map(function (q) { return q.strength; }), 0.4);
      var rk = [], rv = [], rw = [];
      for (var i = 0; i < onsets.length; i++) {
        var on = onsets[i];
        if (on.strength < sth) continue;
        var kk = Math.round((on.t - a) / T);
        var r = on.t - a - kk * T;
        if (Math.abs(r) > 0.15 * T) continue;
        rk.push(kk); rv.push(r); rw.push(on.strength);
      }
      var applied = false;
      if (rk.length > 16) {
        var j0 = 0, sumSq = 0;
        for (var k = k0; k <= k1; k++) {
          while (j0 < rk.length && rk[j0] < k - 8) j0++;
          var vals = [];
          for (var j = j0; j < rk.length && rk[j] <= k + 8; j++) vals.push(rv[j]);
          var c = 0;
          if (vals.length >= 5) { vals.sort(function (x, y) { return x - y; }); c = vals[vals.length >> 1]; }
          corr[k - k0] = c;
        }
        // smooth correction
        var sm = new Float64Array(nb);
        for (k = 0; k < nb; k++) {
          var acc = 0, cc = 0;
          for (var q = Math.max(0, k - 4); q <= Math.min(nb - 1, k + 4); q++) { acc += corr[q]; cc++; }
          sm[k] = acc / cc;
          sumSq += sm[k] * sm[k];
        }
        if (Math.sqrt(sumSq / nb) > 0.008) { corr = sm; applied = true; }
        else corr = new Float64Array(nb);
      }
      function beatTime(k) {
        var kc = clamp(k, k0, k1);
        return a + k * T + corr[kc - k0];
      }
      function timeAt(pos) { // pos in beats (fractional)
        var k = Math.floor(pos), f = pos - k;
        var t0 = beatTime(k), t1 = beatTime(k + 1);
        return t0 + (t1 - t0) * f;
      }
      function posAt(t) {
        var k = Math.floor((t - a) / T);
        // adjust using corrected times
        for (var g = 0; g < 3; g++) {
          if (t < beatTime(k)) k--; else if (t >= beatTime(k + 1)) k++; else break;
        }
        var t0 = beatTime(k), t1 = beatTime(k + 1);
        return k + (t - t0) / (t1 - t0);
      }
      function quantize(t, div) {
        var pos = posAt(t);
        var m = Math.round(pos * div);
        var dev = Math.abs(pos * div - m);
        if (dev <= 0.35) return { t: timeAt(m / div), snapped: true, m: m, sub: ((m % div) + div) % div, beat: Math.floor(m / div) };
        return { t: t, snapped: false, m: null, sub: -1, beat: Math.floor(pos) };
      }
      return {
        T: T, a: a, k0: k0, k1: k1, corrApplied: applied,
        beatTime: beatTime, timeAt: timeAt, posAt: posAt, quantize: quantize, barPhase: 0
      };
    }

    function estimateBarPhase(F, O, grid) {
      var fps = F.fps, best = -1, bm = 0;
      var low = O.lowFlux;
      for (var m = 0; m < 4; m++) {
        var s = 0;
        for (var k = grid.k0; k <= grid.k1; k++) {
          if ((((k % 4) + 4) % 4) !== m) continue;
          var fr = grid.beatTime(k) * fps;
          if (fr < 0 || fr >= F.n - 1) continue;
          s += interp(low, fr) + 0.5 * interp(O.odf, fr);
        }
        if (s > best) { best = s; bm = m; }
      }
      return bm;
    }

    // ------------------------------------------------------------------
    // Preview start: loudest ~15 s window, snapped to a bar start
    // ------------------------------------------------------------------
    function findPreviewStart(F, odf, grid, duration) {
      var fps = F.fps, n = F.n;
      var win = Math.round(15 * fps);
      if (duration <= 16 || n <= win) return 0;
      var e = new Float64Array(n + 1), od = new Float64Array(n + 1);
      for (var i = 0; i < n; i++) {
        e[i + 1] = e[i] + Math.pow(10, F.level[i] / 10);
        od[i + 1] = od[i] + odf[i];
      }
      var lastStart = Math.min(n - win, Math.floor((duration - 15) * fps));
      var eMax = 1e-12, oMax = 1e-12;
      for (i = 0; i <= lastStart; i += 4) {
        eMax = Math.max(eMax, e[i + win] - e[i]);
        oMax = Math.max(oMax, od[i + win] - od[i]);
      }
      var best = -1, bi = 0;
      for (i = 0; i <= lastStart; i += 4) {
        var rel = i / fps / duration;
        var s = 0.65 * (e[i + win] - e[i]) / eMax + 0.35 * (od[i + win] - od[i]) / oMax;
        if (rel >= 0.2 && rel <= 0.75) s += 0.04;
        if (s > best) { best = s; bi = i; }
      }
      var t = bi / fps;
      // snap to nearest bar start not later than t + 1 beat
      var barLen = grid.T * 4;
      var pos = grid.posAt(t);
      var barIdx = Math.floor((pos - grid.barPhase) / 4);
      var cand = grid.timeAt(barIdx * 4 + grid.barPhase);
      var cand2 = grid.timeAt((barIdx + 1) * 4 + grid.barPhase);
      var tt = (cand2 - t) < grid.T ? cand2 : cand;
      if (!(tt >= 0)) tt = 0;
      if (tt > duration - 15) tt = Math.max(0, duration - 15);
      if (Math.abs(tt - t) > barLen) tt = t;
      return Math.round(tt * 100) / 100;
    }

    // ------------------------------------------------------------------
    // Chart generation per difficulty
    // ------------------------------------------------------------------
    function buildCandidates(A, diff) {
      var cfg = CFG[diff], div = cfg.div, grid = A.grid;
      var map = {}, list = [];
      var ons = A.onsets;
      for (var i = 0; i < ons.length; i++) {
        var on = ons[i];
        var q = grid.quantize(on.t, div);
        var key = q.snapped ? 'g' + q.m : 'r' + i;
        var c = map[key];
        if (!c) {
          c = map[key] = {
            t: q.t, snapped: q.snapped, sub: q.sub, beat: q.beat, strength: 0, src: on,
            lowF: 0, midF: 0, highF: 0, sus8: 0, sus12: 0, pitch: on.pitch, pv: on.pitchVal, rawT: on.t
          };
          list.push(c);
        }
        if (on.strength > c.strength) {
          c.strength = c.strength * 0.3 + on.strength;
          c.src = on; c.pitch = on.pitch; c.pv = on.pitchVal; c.rawT = on.t;
        } else c.strength += 0.3 * on.strength;
        if (on.lowF > c.lowF) c.lowF = on.lowF;
        if (on.midF > c.midF) c.midF = on.midF;
        if (on.highF > c.highF) c.highF = on.highF;
        if (on.strength > 0.3 * c.src.strength) {
          if (on.sus8 > c.sus8) c.sus8 = on.sus8;
          if (on.sus12 > c.sus12) c.sus12 = on.sus12;
        }
      }
      list.sort(function (x, y) { return x.t - y.t; });
      // salience: global + local normalised strength, times metric weight
      var strengths = list.map(function (c) { return c.strength; });
      var gRef = percentileOf(strengths, 0.9) || 1;
      var times = list.map(function (c) { return c.t; });
      var j0 = 0, j1 = 0, win = 4;
      for (i = 0; i < list.length; i++) {
        c = list[i];
        while (times[j0] < c.t - win) j0++;
        while (j1 < list.length && times[j1] <= c.t + win) j1++;
        var loc = [];
        for (var j = j0; j < j1; j++) loc.push(list[j].strength);
        var lRef = Math.max(percentileOf(loc, 0.9), 0.35 * gRef);
        var sg = Math.min(c.strength / gRef, 2), sl = Math.min(c.strength / lRef, 1.5);
        var mw;
        if (!c.snapped) mw = cfg.metric[cfg.metric.length - 1];
        else if (c.sub === 0) mw = cfg.metric[0];
        else if (div === 4) mw = c.sub === 2 ? cfg.metric[1] : cfg.metric[2];
        else mw = cfg.metric[1];
        var bInBar = (((c.beat - A.grid.barPhase) % 4) + 4) % 4;
        c.downbeat = c.snapped && c.sub === 0 && bInBar === 0;
        if (c.snapped && c.sub === 0) mw *= bInBar === 0 ? 1.1 : bInBar === 2 ? 1.04 : 1.0;
        c.sal = (0.6 * sg + 0.4 * sl) * mw;
      }
      return list;
    }

    function greedySelect(cands, count, cfg, tMin, tMax) {
      var order = cands.slice().sort(function (x, y) { return y.sal - x.sal || x.t - y.t; });
      var ts = [], sel = [];
      for (var i = 0; i < order.length && sel.length < count; i++) {
        var c = order[i];
        if (c.t < tMin || c.t > tMax) continue;
        var p = lowerBound(ts, c.t);
        if (p > 0 && c.t - ts[p - 1] < cfg.minGap - 1e-6) continue;
        if (p < ts.length && ts[p] - c.t < cfg.minGap - 1e-6) continue;
        var a = lowerBound(ts, c.t - 1), b = lowerBound(ts, c.t + 1);
        if (b - a >= cfg.cap2s) continue;
        ts.splice(p, 0, c.t);
        sel.push(c);
      }
      sel.sort(function (x, y) { return x.t - y.t; });
      return sel;
    }

    function makeEvents(sel) {
      // pitch rank among the selected events -> left/right lane target
      var order = sel.map(function (c, k) { return k; }).sort(function (a, b) { return sel[a].pv - sel[b].pv || a - b; });
      var rank = new Float64Array(sel.length);
      for (var i = 0; i < order.length; i++) {
        rank[order[i]] = order.length > 1 ? i / (order.length - 1) : 0.5;
        if (i && sel[order[i]].pv === sel[order[i - 1]].pv) rank[order[i]] = rank[order[i - 1]];
      }
      return sel.map(function (c, k) {
        var tot = c.lowF + c.midF + c.highF + 1e-9;
        var pos = 0.6 * rank[k] + 0.4 * (0.5 + 0.5 * (c.highF - c.lowF) / tot);
        pos = clamp((pos - 0.5) * 1.35 + 0.5, 0, 1);
        c.pitch = rank[k];
        c.target = pos * 5;
        return {
          t: c.t, sal: c.sal, pitch: c.pitch, target: c.target, lowF: c.lowF, midF: c.midF, highF: c.highF,
          sus8: c.sus8, sus12: c.sus12, downbeat: c.downbeat, sub: c.sub, snapped: c.snapped,
          chord: false, hold: false, dur: 0, flick: false
        };
      });
    }

    function chooseHolds(ev, A, diff, totalTarget, expectedNotes) {
      var cfg = CFG[diff], grid = A.grid, beat = grid.T, div = cfg.div;
      var base = Math.max(ev.length, Math.min(totalTarget, expectedNotes));
      var want = Math.round(cfg.holdFrac * base);
      var maxHolds = Math.floor(0.145 * base);
      var tEnd = A.noteEnd;
      var chosen = [];
      function tryPass(susKey, minLen) {
        var cands = [];
        for (var i = 0; i < ev.length; i++) {
          var e = ev[i];
          if (e.hold) continue;
          var sus = Math.min(e[susKey], 4.2);
          if (sus < minLen) continue;
          if (sus < 0.4) continue;
          // quantise end down to the grid
          var endPos = grid.posAt(e.t + sus);
          var endT = grid.timeAt(Math.floor(endPos * div + 0.15) / div);
          var dur = endT - e.t;
          if (dur > 4) { endT = grid.timeAt(Math.floor(grid.posAt(e.t + 4) * div) / div); dur = endT - e.t; }
          if (dur < 0.4 || dur > 4 || endT > tEnd) continue;
          cands.push({ i: i, dur: dur, score: Math.sqrt(dur) * e.sal });
        }
        cands.sort(function (x, y) { return y.score - x.score || x.i - y.i; });
        for (var c = 0; c < cands.length && chosen.length < want; c++) {
          var cd = cands[c], e2 = ev[cd.i];
          var s0 = e2.t, s1 = e2.t + cd.dur, ok = true;
          for (var h = 0; h < chosen.length; h++) {
            var hh = chosen[h];
            if (s0 < hh.t + hh.dur + 0.25 && hh.t < s1 + 0.25) { ok = false; break; }
          }
          if (!ok) continue;
          e2.hold = true; e2.dur = cd.dur;
          chosen.push(e2);
        }
      }
      tryPass('sus8', Math.max(0.4, beat));
      if (chosen.length < 0.085 * base) tryPass('sus12', Math.max(0.4, beat * 0.75));
      if (chosen.length > maxHolds) {
        chosen.sort(function (x, y) { return x.sal - y.sal; });
        for (var r = 0; r < chosen.length - maxHolds; r++) { chosen[r].hold = false; chosen[r].dur = 0; }
      }
      return { count: ev.filter(function (e) { return e.hold; }).length, limited: chosen.length < 0.085 * base };
    }

    function inHoldSpan(ev, i) {
      // true if event i starts while a hold (starting before it) is active
      for (var j = i - 1; j >= 0 && ev[i].t - ev[j].t < 4.5; j--) {
        if (ev[j].hold && ev[j].t + ev[j].dur + 0.08 > ev[i].t) return true;
      }
      return false;
    }

    function chooseChords(ev, cfg, want) {
      if (want <= 0) return 0;
      var cands = [];
      for (var i = 0; i < ev.length; i++) {
        var e = ev[i];
        if (e.hold) continue;
        if (i > 0 && e.t - ev[i - 1].t < cfg.chordGap) continue;
        if (i + 1 < ev.length && ev[i + 1].t - e.t < cfg.chordGap) continue;
        if (inHoldSpan(ev, i)) continue;
        var multi = Math.min(e.lowF, Math.max(e.highF, e.midF));
        var sc = e.sal * (1 + 0.8 * Math.min(1, multi)) * (e.downbeat ? 1.25 : e.sub === 0 ? 1.08 : 1);
        cands.push({ i: i, sc: sc });
      }
      cands.sort(function (x, y) { return y.sc - x.sc || x.i - y.i; });
      var n = 0;
      for (var c = 0; c < cands.length && n < want; c++) {
        var e2 = ev[cands[c].i];
        // avoid long runs of chords
        var idx = cands[c].i;
        if (idx > 1 && ev[idx - 1].chord && ev[idx - 2].chord) continue;
        e2.chord = true; n++;
      }
      return n;
    }

    function chooseFlicks(ev, cfg, diff, totalNotes, beat) {
      var want = Math.round(cfg.flickFrac * totalNotes);
      if (want <= 0) return 0;
      var cands = [];
      var sals = ev.map(function (e) { return e.sal; });
      var rankRef = percentileOf(sals, 0.85) || 1;
      for (var i = 0; i < ev.length; i++) {
        var e = ev[i];
        if (e.hold || e.chord) continue;
        if (i > 0 && ev[i - 1].hold && ev[i - 1].t === e.t) continue;
        var gapN = i + 1 < ev.length ? ev[i + 1].t - e.t : 4;
        var gapP = i > 0 ? e.t - ev[i - 1].t : 4;
        var sc = Math.min(1.5, e.sal / rankRef);
        if (gapN >= beat * 0.99) sc += 0.35;
        if (gapN >= beat * 1.99) sc += 0.3;
        if (e.downbeat) sc += 0.15;
        if (e.highF > 0.6 && e.lowF > 0.4) sc += 0.2;
        if (gapP < 0.1) sc -= 0.3;
        cands.push({ i: i, sc: sc });
      }
      cands.sort(function (x, y) { return y.sc - x.sc || x.i - y.i; });
      var placed = [], n = 0;
      for (var c = 0; c < cands.length && n < want; c++) {
        var t = ev[cands[c].i].t, ok = true;
        for (var p = 0; p < placed.length; p++) if (Math.abs(placed[p] - t) < 0.45) { ok = false; break; }
        if (!ok) continue;
        ev[cands[c].i].flick = true;
        placed.push(t); n++;
      }
      return n;
    }

    function laneCost(L, ev, st, rng, tw) {
      var c = tw * Math.abs(L - ev.target);
      var h = st.hist, n = h.length;
      if (n) {
        var p = h[n - 1], dt = ev.t - p.t;
        var fast = dt < 0.16 ? 1 : dt < 0.3 ? (0.3 - dt) / 0.14 : 0;
        var pl = p.lanes[0];
        if (p.lanes.length > 1 && Math.abs(p.lanes[1] - L) < Math.abs(pl - L)) pl = p.lanes[1];
        var mv = L - pl;
        if (mv === 0) c += 0.7 + 1.6 * fast;
        var dp = ev.pitch - p.pitch;
        if (Math.abs(dp) > 0.06) {
          if (mv !== 0) c += ((mv > 0) === (dp > 0)) ? -0.25 : 0.55;
          else c += 0.3;
        }
        if (p.lanes.length === 1 && hand(L) === hand(pl)) {
          c += 0.45 * fast;
          if (n > 1 && h[n - 2].lanes.length === 1 && hand(h[n - 2].lanes[0]) === hand(L) && ev.t - h[n - 2].t < 0.4) c += 0.5 * fast;
          if (Math.abs(mv) === 2) c += 0.25 * fast;
        }
        if (n > 1 && p.lanes.length === 1 && h[n - 2].lanes.length === 1) {
          var p2 = h[n - 2].lanes[0], m1 = pl - p2, dt1 = p.t - h[n - 2].t;
          var even = Math.abs(dt - dt1) < 0.03;
          if (Math.abs(m1) === 1 && mv === m1 && even) c -= 0.35;           // staircase
          if (L === p2 && mv !== 0 && even && dt < 0.35) c -= 0.3;          // trill
        }
      }
      c += 2.6 * (st.usage[L] / st.usageSum - 1 / 6);
      var hu = st.usage[hand(L) * 3] + st.usage[hand(L) * 3 + 1] + st.usage[hand(L) * 3 + 2];
      c += 1.6 * (hu / st.usageSum - 0.5);
      c += rng() * 0.22;
      return c;
    }

    function assignLanes(ev, cfg, rng) {
      var st = { hist: [], usage: [1, 1, 1, 1, 1, 1], usageSum: 6 };
      var handCnt = [0, 0];            // cumulative notes per hand (chord = one each)
      var runHand = -1, runLen = 0;    // current run of free single notes on one hand
      var balK = 3.5;                  // weight of the whole-chart hand-balance term
      var nextOK = [-1e9, -1e9, -1e9, -1e9, -1e9, -1e9];
      var holdHand = -1, holdEnd = -1e9;
      var notes = [];
      var EPS = 1e-6;
      function free(L, t) { return t >= nextOK[L] - EPS; }
      function place(L, e, isHold, isFlick) {
        var end = isHold ? e.t + e.dur : e.t;
        nextOK[L] = end + (isFlick ? Math.max(cfg.jack, 0.25) : cfg.jack) + 0.002;
        for (var q = 0; q < 6; q++) st.usage[q] *= 0.92;
        st.usage[L] += 1;
        var s = 0; for (q = 0; q < 6; q++) s += st.usage[q];
        st.usageSum = s;
        handCnt[hand(L)]++;
        var note = { t: e.t, lane: L, type: isHold ? 'hold' : isFlick ? 'flick' : 'tap' };
        if (isHold) note.dur = e.dur;
        notes.push(note);
      }
      for (var i = 0; i < ev.length; i++) {
        var e = ev[i];
        var block = (holdHand >= 0 && e.t < holdEnd + 0.08) ? holdHand : -1;
        if (block < 0) holdHand = -1;
        var bestC = Infinity, bl = -1, br = -1, L;
        if (e.chord && block < 0) {
          for (var l = 0; l < 3; l++) {
            if (!free(l, e.t)) continue;
            var cl = laneCost(l, e, st, rng, 0.1);
            for (var r = 3; r < 6; r++) {
              if (!free(r, e.t)) continue;
              var cc = cl + laneCost(r, e, st, rng, 0.1) + (l + r === 5 ? -0.15 : 0);
              if (cc < bestC) { bestC = cc; bl = l; br = r; }
            }
          }
          if (bl >= 0) {
            place(bl, e, false, false);
            place(br, e, false, false);
            st.hist.push({ t: e.t, lanes: [bl, br], pitch: e.pitch });
            runHand = 2; runLen = 1;         // a chord continues a run on either hand
            continue;
          }
        }
        bestC = Infinity; bl = -1;
        // a hold pushes every note inside its span to the other hand: choose the
        // hold hand so that the whole-chart hand balance stays even
        var holdBal = null;
        var imb = (handCnt[0] - handCnt[1]) / Math.max(24, handCnt[0] + handCnt[1]);
        if (e.hold && block < 0) {
          var m = 0;
          for (var j = i + 1; j < ev.length && ev[j].t < e.t + e.dur + 0.08; j++) m++;
          var D = handCnt[0] - handCnt[1];
          holdBal = [Math.abs(D + 1 - m), Math.abs(D - 1 + m)];
        }
        for (L = 0; L < 6; L++) {
          if (block >= 0 && hand(L) === block) continue;
          if (!free(L, e.t)) continue;
          var c = laneCost(L, e, st, rng, 0.27);
          if (e.hold && st.lastHoldHand !== undefined && hand(L) === st.lastHoldHand) c += 0.2;
          if (holdBal) c += 0.12 * holdBal[hand(L)];
          else c += balK * (hand(L) === 0 ? imb : -imb);
          // cap runs of free single notes on one hand (hard/expert 3, normal 4)
          if (cfg.handRun && block < 0 && runLen >= cfg.handRun && (hand(L) === runHand || runHand === 2)) c += 2;
          if (c < bestC) { bestC = c; bl = L; }
        }
        if (bl < 0) continue; // unplayable -> drop
        var isHold = e.hold && block < 0;
        place(bl, e, isHold, e.flick && !isHold);
        if (isHold) { holdHand = hand(bl); holdEnd = e.t + e.dur; st.lastHoldHand = holdHand; }
        if (block >= 0) { runHand = -1; runLen = 0; }       // forced by a hold on the other hand
        else if (hand(bl) === runHand || runHand === 2) { runHand = hand(bl); runLen++; }
        else { runHand = hand(bl); runLen = 1; }
        st.hist.push({ t: e.t, lanes: [bl], pitch: e.pitch });
        if (st.hist.length > 8) st.hist.shift();
      }
      return notes;
    }

    // Final validation/repair: returns a new, constraint-satisfying note list.
    function repairNotes(notes, diff, duration) {
      var cfg = CFG[diff];
      var EPS = 1e-6;
      var src = notes.filter(function (n) {
        return n && isFinite(n.t) && n.t >= LEAD_IN - EPS && n.t <= duration - 0.02 && n.lane >= 0 && n.lane <= 5;
      }).map(function (n) {
        var o = { t: round4(n.t), lane: n.lane | 0, type: n.type };
        if (n.type === 'hold') {
          var d = round4(n.dur);
          if (!(d >= 0.4) || n.t + d > duration - 0.01) o.type = 'tap';
          else o.dur = Math.min(4, d);
        }
        return o;
      });
      var pri = { hold: 0, flick: 1, tap: 2 };
      src.sort(function (a, b) { return a.t - b.t || pri[a.type] - pri[b.type] || a.lane - b.lane; });
      var out = [];
      var nextOK = [-1e9, -1e9, -1e9, -1e9, -1e9, -1e9];
      var hold = null; // {hand, end}
      var removed = 0, moved = 0;
      var i = 0;
      while (i < src.length) {
        var t = src[i].t, g = [];
        while (i < src.length && src[i].t - t < 0.0005) { g.push(src[i]); i++; }
        if (hold && t >= hold.end + 0.08 - EPS) hold = null;
        var maxN = diff === 'easy' ? 1 : 2;
        if (hold) maxN = 1;
        var kept = [];
        for (var k = 0; k < g.length; k++) {
          var n = g[k];
          if (kept.length >= maxN) { removed++; continue; }
          if (n.type === 'hold' && (hold || kept.some(function (q) { return q.type === 'hold'; }))) { n.type = 'tap'; delete n.dur; }
          var needHand = -1, banHand = -1;
          if (hold) banHand = hold.hand;
          if (kept.length) needHand = 1 - hand(kept[0].lane);
          var okLane = function (L) {
            if (needHand >= 0 && hand(L) !== needHand) return false;
            if (banHand >= 0 && hand(L) === banHand) return false;
            if (t < nextOK[L] - EPS) return false;
            for (var q = 0; q < kept.length; q++) if (kept[q].lane === L) return false;
            return true;
          };
          if (!okLane(n.lane)) {
            var bestL = -1, bd = 99;
            for (var L = 0; L < 6; L++) {
              if (!okLane(L)) continue;
              var dd = Math.abs(L - n.lane) + (hand(L) !== hand(n.lane) ? 0.5 : 0);
              if (dd < bd) { bd = dd; bestL = L; }
            }
            if (bestL < 0) { removed++; continue; }
            n.lane = bestL; moved++;
          }
          kept.push(n);
        }
        for (k = 0; k < kept.length; k++) {
          var m = kept[k];
          var end = m.type === 'hold' ? m.t + m.dur : m.t;
          nextOK[m.lane] = end + (m.type === 'flick' ? Math.max(cfg.jack, 0.25) : cfg.jack);
          if (m.type === 'hold') hold = { hand: hand(m.lane), end: m.t + m.dur };
          out.push(m);
        }
      }
      return { notes: out, removed: removed, moved: moved };
    }

    // Independent constraint checker. Returns array of violation strings.
    function validateChart(chart, duration) {
      var errs = [];
      var diff = chart.difficulty, cfg = CFG[diff];
      if (!cfg) return ['unknown difficulty'];
      var notes = chart.notes || [];
      var EPS = 1e-4;
      var i;
      for (i = 0; i < notes.length; i++) {
        var n = notes[i];
        if (i && n.t < notes[i - 1].t) errs.push('unsorted@' + i);
        if (!(n.lane >= 0 && n.lane <= 5 && (n.lane | 0) === n.lane)) errs.push('lane@' + i);
        if (n.type !== 'tap' && n.type !== 'flick' && n.type !== 'hold') errs.push('type@' + i);
        if (n.type === 'hold' && !(n.dur >= 0.4 - EPS && n.dur <= 4 + EPS)) errs.push('holddur@' + i);
        if (n.t < LEAD_IN - EPS) errs.push('leadin@' + i);
        if (n.t + (n.dur || 0) > duration + EPS) errs.push('pastend@' + i);
      }
      // simultaneous groups
      i = 0;
      while (i < notes.length) {
        var g = [notes[i]], j = i + 1;
        while (j < notes.length && Math.abs(notes[j].t - notes[i].t) < 0.001) { g.push(notes[j]); j++; }
        if (g.length > (diff === 'easy' ? 1 : 2)) errs.push('chordsize@' + notes[i].t);
        if (g.length === 2 && hand(g[0].lane) === hand(g[1].lane)) errs.push('chordhand@' + notes[i].t);
        i = j;
      }
      // per-lane gaps
      var last = [null, null, null, null, null, null];
      for (i = 0; i < notes.length; i++) {
        n = notes[i];
        var p = last[n.lane];
        if (p) {
          var gap = n.t - (p.t + (p.type === 'hold' ? p.dur : 0));
          if (gap < cfg.jack - EPS) errs.push('jack@' + n.t + ' lane' + n.lane + ' gap' + gap.toFixed(3));
          if (p.type === 'flick' && n.t - p.t < 0.25 - EPS) errs.push('flickgap@' + n.t);
        }
        last[n.lane] = n;
      }
      // holds: exclusivity, other-hand-only, no overlapping holds
      for (i = 0; i < notes.length; i++) {
        var h = notes[i];
        if (h.type !== 'hold') continue;
        var end = h.t + h.dur;
        for (j = 0; j < notes.length; j++) {
          if (j === i) continue;
          var q = notes[j];
          if (q.t < h.t - EPS || q.t > end + EPS) continue;
          if (q.lane === h.lane) errs.push('holdlane@' + q.t);
          else if (hand(q.lane) === hand(h.lane)) errs.push('holdhand@' + q.t);
          if (q.type === 'hold' && q.t >= h.t) errs.push('holdoverlap@' + q.t);
        }
      }
      return errs;
    }

    function computeLevel(notes, diff, activeDur) {
      var cfg = CFG[diff];
      if (!notes.length || activeDur <= 0) return cfg.level[0];
      var avg = notes.length / activeDur;
      var t0 = notes[0].t, t1 = notes[notes.length - 1].t;
      var wins = [], j0 = 0, j1 = 0;
      for (var t = t0; t <= t1; t += 1) {
        while (j0 < notes.length && notes[j0].t < t) j0++;
        while (j1 < notes.length && notes[j1].t < t + 4) j1++;
        wins.push((j1 - j0) / 4);
      }
      var peak = wins.length ? percentileOf(wins, 0.9) : avg;
      var chords = 0;
      for (var i = 1; i < notes.length; i++) if (notes[i].t === notes[i - 1].t) chords++;
      var m = 0.55 * avg + 0.45 * peak + 1.5 * chords / notes.length;
      var f = clamp((m - cfg.levelM[0]) / (cfg.levelM[1] - cfg.levelM[0]), 0, 1);
      return Math.round(cfg.level[0] + (cfg.level[1] - cfg.level[0]) * f);
    }

    function makeChartOnce(diff, A, density, seed) {
      var cfg = CFG[diff];
      var rng = mulberry32(seed);
      var dur = A.activeDur;
      var totalTarget = Math.max(0, Math.round(density * dur));
      var cands = A.candCache[diff] || (A.candCache[diff] = buildCandidates(A, diff));
      var E = Math.round(totalTarget / (1 + cfg.chordFrac));
      var sel = greedySelect(cands, E, cfg, A.noteStart, A.noteEnd);
      var ev = makeEvents(sel);
      var chordWant = 0;
      if (diff !== 'easy') {
        chordWant = Math.max(0, totalTarget - ev.length);
        chordWant = Math.min(chordWant, Math.floor(cfg.chordMax * ev.length));
        chordWant = Math.max(chordWant, Math.round(0.5 * cfg.chordFrac * ev.length));
      }
      var hres = chooseHolds(ev, A, diff, totalTarget, ev.length + chordWant), nHold = hres.count;
      var nChord = chooseChords(ev, cfg, chordWant);
      chooseFlicks(ev, cfg, diff, ev.length + nChord, A.grid.T);
      var raw = assignLanes(ev, cfg, rng);
      var rep = repairNotes(raw, diff, A.duration);
      var notes = rep.notes;
      var chart = { version: 1, difficulty: diff, level: computeLevel(notes, diff, dur), notes: notes };
      var exhausted = sel.length < E;
      return {
        chart: chart, density: notes.length / dur,
        limited: exhausted, holdLimited: hres.limited, events: ev.length, chords: nChord, holds: nHold,
        repaired: rep.removed + rep.moved, candidates: cands.length
      };
    }

    function makeChart(diff, A, seed) {
      var cfg = CFG[diff];
      var lo = cfg.density[0], hi = cfg.density[1];
      var target = lo + (hi - lo) * (0.2 + 0.6 * A.busy);
      var res = null;
      for (var attempt = 0; attempt < 4; attempt++) {
        res = makeChartOnce(diff, A, target, seed);
        if (res.density >= lo + 0.03 * (hi - lo) && res.density <= hi) break;
        if (res.density > hi) { target *= (hi - 0.05) / res.density; continue; }
        if (res.limited) break;
        var nt = target * (lo + 0.12 * (hi - lo)) / Math.max(res.density, 0.05);
        if (nt <= target + 1e-3) break;
        target = Math.min(nt, hi * 1.3);
      }
      res.target = target;
      return res;
    }

    // ------------------------------------------------------------------
    // Main analysis pipeline (generator)
    // ------------------------------------------------------------------
    function emptyAnalysis(duration) {
      var charts = {};
      for (var i = 0; i < DIFFS.length; i++) {
        charts[DIFFS[i]] = { version: 1, difficulty: DIFFS[i], level: CFG[DIFFS[i]].level[0], notes: [] };
      }
      return { bpm: 120, bpmAuto: 120, offset: 0, duration: duration, previewStart: 0, charts: charts };
    }

    function* analyzeIter(samples, sampleRate, opts) {
      opts = opts || {};
      var manual = manualBpm(opts.bpm);
      yield { p: 0, label: '오디오 준비 중' };
      var sr = sampleRate || SR;
      var duration = samples.length / sr;
      var x = samples;
      if (Math.abs(sr - SR) > 0.5) { x = resample(samples, sr, SR); sr = SR; }
      // normalise level (robust peak)
      var peak = 0, step = Math.max(1, Math.floor(x.length / 400000));
      var absVals = [];
      for (var i = 0; i < x.length; i += step) absVals.push(Math.abs(x[i]));
      peak = percentileOf(absVals, 0.9995);
      if (!(peak > 1e-6) || duration < 2) {
        yield { p: 1, label: '완료' };
        var empty = emptyAnalysis(duration);
        if (manual !== null) empty.bpm = Math.round(manual * 1000) / 1000;
        return empty;
      }
      if (Math.abs(peak - 1) > 1e-3) {
        var g = 1 / peak, y = new Float32Array(x.length);
        for (i = 0; i < x.length; i++) y[i] = x[i] * g;
        x = y;
      }
      yield { p: 0.03, label: '스펙트럼 분석 중' };
      var it = stftFeatures(x, sr, 0.03, 0.55), r;
      while (!(r = it.next()).done) yield { p: r.value, label: '스펙트럼 분석 중' };
      var F = r.value;
      yield { p: 0.56, label: '온셋 검출 중' };
      var O = detectOnsets(F);
      analyzeSustain(F, O.onsets);
      yield { p: 0.64, label: '템포 추정 중' };
      var autoTempo = estimateTempo(F, O);
      var tempo = manual !== null ? overrideTempo(autoTempo, F, O, manual) : autoTempo;
      yield { p: 0.7, label: '박자 정렬 중' };
      var grid = makeGrid(tempo, O.onsets, duration);
      grid.barPhase = estimateBarPhase(F, O, grid);

      var noteStart = Math.max(LEAD_IN + 0.001, O.firstActive - 0.05);
      var noteEnd = Math.min(duration - 0.05, O.lastActive + 0.1);
      var activeDur = Math.max(1, noteEnd - noteStart);
      // busyness: number of 16th-grid onset slots per second
      var slots = {}, ns = 0;
      for (i = 0; i < O.onsets.length; i++) {
        var q = grid.quantize(O.onsets[i].t, 4);
        var key = q.snapped ? q.m : 'r' + i;
        if (!slots[key] && O.onsets[i].t >= noteStart) { slots[key] = 1; ns++; }
      }
      var rate = ns / activeDur;
      var busy = clamp((rate - 2.5) / 4.5, 0, 1);
      var A = {
        onsets: O.onsets, grid: grid, duration: duration, noteStart: noteStart, noteEnd: noteEnd,
        activeDur: activeDur, busy: busy, candCache: {}
      };
      var seedBase = hashInts([O.onsets.length, Math.round(tempo.bpm * 1000), Math.round(duration * 1000)]);
      var charts = {}, info = {};
      for (var d = 0; d < DIFFS.length; d++) {
        var diff = DIFFS[d];
        yield { p: 0.74 + 0.06 * d, label: '채보 생성 중 (' + DIFF_LABEL[diff] + ')' };
        var res = makeChart(diff, A, (seedBase + (d + 1) * 0x9E3779B1) >>> 0);
        charts[diff] = res.chart;
        info[diff] = {
          density: res.density, target: res.target, limited: res.limited, events: res.events,
          chords: res.chords, holds: res.holds, holdLimited: res.holdLimited, repaired: res.repaired, candidates: res.candidates
        };
      }
      yield { p: 0.98, label: '마무리 중' };
      var preview = findPreviewStart(F, O.odf, grid, duration);
      var bpm = Math.round(tempo.bpm * 1000) / 1000;
      var offset = grid.beatTime(Math.ceil((0 - grid.a) / grid.T - 1e-9));
      if (offset < 0) offset += grid.T;
      var out = {
        bpm: bpm,
        bpmAuto: Math.round(autoTempo.bpm * 1000) / 1000,
        offset: Math.round(offset * 10000) / 10000,
        duration: duration,
        previewStart: preview,
        charts: charts
      };
      if (opts.debug) {
        out.debug = {
          onsets: O.onsets.map(function (o) { return o.t; }),
          onsetInfo: O.onsets,
          tempo: { bpm: tempo.bpm, period: tempo.period, phase: tempo.phase, candidates: tempo.candidates, rTest: tempo.rTest, fitCount: tempo.fitCount, manual: !!tempo.manual, autoBpm: autoTempo.bpm },
          grid: { T: grid.T, a: grid.a, barPhase: grid.barPhase, corrApplied: grid.corrApplied },
          noteStart: noteStart, noteEnd: noteEnd, activeDur: activeDur, busy: busy, rate: rate,
          firstActive: O.firstActive, lastActive: O.lastActive, info: info
        };
      }
      yield { p: 1, label: '완료' };
      return out;
    }

    function analyze(samples, sampleRate, opts) {
      opts = opts || {};
      var it = analyzeIter(samples, sampleRate, opts), r;
      while (!(r = it.next()).done) {
        if (opts.onProgress && r.value) opts.onProgress(r.value.p, r.value.label);
      }
      return r.value;
    }

    return {
      VERSION: VERSION,
      SAMPLE_RATE: SR,
      DIFFICULTIES: DIFFS.slice(),
      CONFIG: CFG,
      analyze: analyze,
      analyzeIter: analyzeIter,
      resample: resample,
      validateChart: validateChart,
      repairNotes: repairNotes,
      _makeFFT: makeFFT,
      _mulberry32: mulberry32
    };
  }

  var core = chartGenCoreFactory();
  core.__factory = chartGenCoreFactory;
  core.__source = function () { return '(' + chartGenCoreFactory.toString() + ')()'; };

  if (typeof window !== 'undefined' && window.PB) window.PB.ChartGenCore = core;
  if (typeof module !== 'undefined' && module.exports) module.exports = core;
})();
