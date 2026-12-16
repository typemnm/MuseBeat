window.PB = window.PB || {};
/*
 * PRISMA BEAT — ChartGen (browser wrapper)
 * PB.ChartGen.generate(audioBuffer, { bpm, onProgress(p, label) }) -> Promise<Analysis>
 *  opts.bpm (optional, 40..300): manual tempo, forwarded to the core on both paths
 *  1. mono downmix (+ resample to 22050 Hz) on the main thread
 *  2. analysis in a Blob inline Web Worker whose source is assembled from
 *     PB.ChartGenCore.__source() (works in the single-file build too)
 *  3. if the Worker cannot be created / does not respond / fails:
 *     chunked asynchronous execution of PB.ChartGenCore.analyzeIter on the main thread
 */
(function () {
  'use strict';

  var TARGET_SR = 22050;
  var READY_TIMEOUT_MS = 4000;
  var SLICE_MS = 14;
  var workerSrcCache = null;

  function now() {
    return (typeof performance !== 'undefined' && performance.now) ? performance.now() : Date.now();
  }

  function core() {
    var c = window.PB && window.PB.ChartGenCore;
    if (!c) throw new Error('PB.ChartGenCore가 로드되지 않았습니다');
    return c;
  }

  // mono downmix + resample to 22050 Hz
  function prepare(audioBuffer) {
    var nCh = audioBuffer.numberOfChannels, len = audioBuffer.length;
    var mono = new Float32Array(len);
    if (nCh === 1) {
      mono.set(audioBuffer.getChannelData(0));
    } else {
      for (var c = 0; c < nCh; c++) {
        var d = audioBuffer.getChannelData(c);
        for (var i = 0; i < len; i++) mono[i] += d[i];
      }
      var g = 1 / nCh;
      for (i = 0; i < len; i++) mono[i] *= g;
    }
    var sr = audioBuffer.sampleRate;
    if (Math.abs(sr - TARGET_SR) > 0.5) {
      mono = core().resample(mono, sr, TARGET_SR);
      sr = TARGET_SR;
    }
    return { samples: mono, sampleRate: sr };
  }

  // Runs inside the worker (serialised with toString; must be self-contained).
  function workerMain() {
    var lastP = -1;
    self.onmessage = function (e) {
      var d = e.data || {};
      if (d.type !== 'analyze') return;
      try {
        var res = PB.ChartGenCore.analyze(d.samples, d.sampleRate, {
          bpm: d.bpm,
          onProgress: function (p, label) {
            if (p - lastP >= 0.01 || p >= 1) {
              lastP = p;
              self.postMessage({ type: 'progress', p: p, label: label });
            }
          }
        });
        self.postMessage({ type: 'done', analysis: res });
      } catch (err) {
        self.postMessage({ type: 'error', message: (err && (err.stack || err.message)) || String(err) });
      }
    };
    self.postMessage({ type: 'ready' });
  }

  function workerSource() {
    if (!workerSrcCache) {
      workerSrcCache = '"use strict";\nvar PB = {};\nPB.ChartGenCore = ' + core().__source() + ';\n(' +
        workerMain.toString() + ')();\n';
    }
    return workerSrcCache;
  }

  function runWorker(prep, bpm, onProgress) {
    return new Promise(function (resolve, reject) {
      var url = null, worker = null, timer = null, settled = false, sent = false;
      function cleanup() {
        if (timer) { clearTimeout(timer); timer = null; }
        if (worker) { try { worker.terminate(); } catch (e) { /* ignore */ } worker = null; }
        if (url) { try { URL.revokeObjectURL(url); } catch (e) { /* ignore */ } url = null; }
      }
      function fail(msg) {
        if (settled) return;
        settled = true;
        cleanup();
        var err = new Error(msg);
        err.dataTransferred = sent;
        reject(err);
      }
      try {
        var blob = new Blob([workerSource()], { type: 'application/javascript' });
        url = URL.createObjectURL(blob);
        worker = new Worker(url);
      } catch (e) {
        fail('worker create failed: ' + (e && e.message));
        return;
      }
      timer = setTimeout(function () { fail('worker did not respond'); }, READY_TIMEOUT_MS);
      worker.onerror = function (ev) {
        if (ev && ev.preventDefault) ev.preventDefault();
        fail('worker error: ' + ((ev && ev.message) || 'unknown'));
      };
      worker.onmessage = function (e) {
        var d = e.data || {};
        if (settled) return;
        if (d.type === 'ready') {
          if (timer) { clearTimeout(timer); timer = null; }
          sent = true;
          // transfer the sample buffer (zero copy)
          worker.postMessage({ type: 'analyze', samples: prep.samples, sampleRate: prep.sampleRate, bpm: bpm }, [prep.samples.buffer]);
        } else if (d.type === 'progress') {
          onProgress(d.p, d.label);
        } else if (d.type === 'done') {
          settled = true;
          cleanup();
          resolve(d.analysis);
        } else if (d.type === 'error') {
          fail('analysis error in worker: ' + d.message);
        }
      };
    });
  }

  function runMainThread(prep, bpm, onProgress) {
    return new Promise(function (resolve, reject) {
      var it;
      try { it = core().analyzeIter(prep.samples, prep.sampleRate, { bpm: bpm }); } catch (e) { reject(e); return; }
      function step() {
        var t0 = now();
        try {
          for (;;) {
            var r = it.next();
            if (r.done) { resolve(r.value); return; }
            if (r.value) onProgress(r.value.p, r.value.label);
            if (now() - t0 > SLICE_MS) break;
          }
        } catch (e) { reject(e); return; }
        setTimeout(step, 0);
      }
      setTimeout(step, 0);
    });
  }

  function canUseWorker() {
    return typeof Worker === 'function' && typeof Blob === 'function' &&
      typeof URL !== 'undefined' && typeof URL.createObjectURL === 'function';
  }

  function generate(audioBuffer, opts) {
    opts = opts || {};
    var lastP = 0;
    function report(p, label) {
      if (!opts.onProgress) return;
      p = Math.max(lastP, Math.min(1, p));
      lastP = p;
      try { opts.onProgress(p, label); } catch (e) { /* listener errors must not break analysis */ }
    }
    var mapped = function (p, label) { report(0.05 + 0.95 * p, label); };
    // only plain numbers are forwarded (structured-clone safe); range checks are done by the core
    var bpm = typeof opts.bpm === 'number' ? opts.bpm : undefined;

    return new Promise(function (resolve, reject) {
      if (!audioBuffer || !audioBuffer.length || typeof audioBuffer.getChannelData !== 'function') {
        reject(new Error('오디오 데이터가 비어 있습니다'));
        return;
      }
      report(0, '오디오 준비 중');
      setTimeout(function () { // let the UI paint the progress bar first
        var prep;
        try { prep = prepare(audioBuffer); } catch (e) { reject(e); return; }
        report(0.05, '오디오 준비 중');

        function finish(path, analysis) {
          api.lastPath = path;
          if (analysis && isFinite(audioBuffer.duration)) analysis.duration = audioBuffer.duration;
          report(1, '완료');
          resolve(analysis);
        }
        function fallback(reason) {
          if (reason) api.lastFallbackReason = reason;
          var p2 = prep;
          if (!p2.samples.length || (reason && reason.dataTransferred)) {
            try { p2 = prepare(audioBuffer); } catch (e) { reject(e); return; }
          }
          runMainThread(p2, bpm, mapped).then(function (a) { finish('main', a); }, reject);
        }

        if (opts.forceMainThread || api.forceMainThread || !canUseWorker()) {
          fallback(null);
          return;
        }
        runWorker(prep, bpm, mapped).then(function (a) { finish('worker', a); }, function (err) { fallback(err); });
      }, 0);
    });
  }

  var api = {
    generate: generate,
    lastPath: null,              // 'worker' | 'main' (diagnostics)
    lastFallbackReason: null,
    forceMainThread: false,
    _workerSource: workerSource,
    _prepare: prepare
  };
  PB.ChartGen = api;
})();
