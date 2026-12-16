window.PB = window.PB || {};
(function () {
  'use strict';

  var STORAGE_KEY = 'pb.settings';

  var DEFAULTS = {
    noteSpeed: 8,
    audioOffsetMs: 0,
    musicVolume: 0.8,
    sfxVolume: 0.7,
    keysTap: ['KeyS', 'KeyD', 'KeyF', 'KeyJ', 'KeyK', 'KeyL'],
    keysFlick: ['KeyW', 'KeyE', 'KeyR', 'KeyU', 'KeyI', 'KeyO'],
    easyFlick: false,
    autoplay: false,
    bgDim: 0.5,
    hitSound: true
  };

  // ---------- small helpers ----------
  function clamp(v, lo, hi) { return v < lo ? lo : (v > hi ? hi : v); }
  function isNum(v) { return typeof v === 'number' && isFinite(v); }
  function roundTo(v, step) { return Math.round(v / step) * step; }

  function deepCopy(o) { return JSON.parse(JSON.stringify(o)); }

  function escapeHtml(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }

  function formatTime(sec) {
    if (!isNum(sec) || sec < 0) return '-:--';
    sec = Math.round(sec);
    var m = Math.floor(sec / 60), s = sec % 60;
    return m + ':' + (s < 10 ? '0' : '') + s;
  }

  function formatScore(n) {
    n = Math.max(0, Math.round(n || 0));
    var s = String(n);
    while (s.length < 7) s = '0' + s;
    return s.replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  }

  function formatInt(n) {
    return String(Math.round(n || 0)).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  }

  /** "아티스트 - 제목.mp3" → {artist, title} */
  function parseFileName(name) {
    var base = String(name || '').replace(/\.[^./\\]{1,6}$/, '').trim();
    if (base.indexOf(' ') < 0 && /_/.test(base)) base = base.replace(/_+/g, ' ');
    var m = base.match(/^(.+?)\s+[-–—]\s+(.+)$/);
    if (m) return { artist: m[1].trim(), title: m[2].trim() };
    return { artist: '', title: base || '제목 없음' };
  }

  /** Human readable label for a KeyboardEvent.code */
  var CODE_LABELS = {
    Space: 'Space', Semicolon: ';', Quote: "'", Comma: ',', Period: '.', Slash: '/',
    Backslash: '\\', BracketLeft: '[', BracketRight: ']', Minus: '-', Equal: '=', Backquote: '`',
    ArrowLeft: '←', ArrowRight: '→', ArrowUp: '↑', ArrowDown: '↓',
    ShiftLeft: 'L Shift', ShiftRight: 'R Shift', ControlLeft: 'L Ctrl', ControlRight: 'R Ctrl',
    AltLeft: 'L Alt', AltRight: 'R Alt', MetaLeft: 'L Meta', MetaRight: 'R Meta',
    Enter: 'Enter', Tab: 'Tab', Backspace: 'BS', CapsLock: 'Caps', IntlBackslash: '\\',
    NumpadAdd: 'Num +', NumpadSubtract: 'Num -', NumpadMultiply: 'Num *', NumpadDivide: 'Num /',
    NumpadDecimal: 'Num .', NumpadEnter: 'Num ↵', Lang1: '한/영', Lang2: '한자',
    HangulMode: '한/영', Hanja: '한자', ContextMenu: 'Menu'
  };
  function keyLabel(code) {
    if (!code) return '-';
    if (CODE_LABELS[code]) return CODE_LABELS[code];
    var m;
    if ((m = code.match(/^Key([A-Z])$/))) return m[1];
    if ((m = code.match(/^Digit(\d)$/))) return m[1];
    if ((m = code.match(/^Numpad(\d)$/))) return 'Num ' + m[1];
    if ((m = code.match(/^F(\d{1,2})$/))) return code;
    return code;
  }

  // ---------- settings ----------
  function sanitize(raw) {
    var d = DEFAULTS, out = deepCopy(DEFAULTS);
    if (!raw || typeof raw !== 'object') return out;
    if (isNum(raw.noteSpeed)) out.noteSpeed = clamp(roundTo(raw.noteSpeed, 0.5), 1, 12);
    if (isNum(raw.audioOffsetMs)) out.audioOffsetMs = clamp(Math.round(raw.audioOffsetMs), -300, 300);
    if (isNum(raw.musicVolume)) out.musicVolume = clamp(raw.musicVolume, 0, 1);
    if (isNum(raw.sfxVolume)) out.sfxVolume = clamp(raw.sfxVolume, 0, 1);
    if (isNum(raw.bgDim)) out.bgDim = clamp(raw.bgDim, 0, 1);
    ['easyFlick', 'autoplay', 'hitSound'].forEach(function (k) {
      if (typeof raw[k] === 'boolean') out[k] = raw[k];
    });
    ['keysTap', 'keysFlick'].forEach(function (k) {
      var arr = raw[k];
      if (Array.isArray(arr) && arr.length === 6 && arr.every(function (c) { return typeof c === 'string' && c; })) {
        out[k] = arr.slice();
      }
    });
    // guard against duplicates after a bad merge: fall back to defaults for both key sets
    var all = out.keysTap.concat(out.keysFlick);
    var dup = all.some(function (c, i) { return all.indexOf(c) !== i; });
    if (dup) { out.keysTap = d.keysTap.slice(); out.keysFlick = d.keysFlick.slice(); }
    // keep unknown extra keys (forward compatible)
    Object.keys(raw).forEach(function (k) { if (!(k in out)) out[k] = raw[k]; });
    return out;
  }

  function loadSettings() {
    var raw = null;
    try { raw = JSON.parse(localStorage.getItem(STORAGE_KEY) || 'null'); } catch (e) { raw = null; }
    return sanitize(raw);
  }

  // ---------- event bus ----------
  var handlers = {};
  function on(ev, fn) { (handlers[ev] = handlers[ev] || []).push(fn); return function () { off(ev, fn); }; }
  function off(ev, fn) { var l = handlers[ev]; if (l) { var i = l.indexOf(fn); if (i >= 0) l.splice(i, 1); } }
  function emit(ev, data) {
    (handlers[ev] || []).slice().forEach(function (fn) {
      try { fn(data); } catch (e) { console.error(e); }
    });
  }

  var settings = loadSettings();

  function saveSettings() {
    // normalise in place so every holder of the object sees clean values
    var clean = sanitize(settings);
    Object.keys(clean).forEach(function (k) { settings[k] = clean[k]; });
    try { localStorage.setItem(STORAGE_KEY, JSON.stringify(settings)); } catch (e) { /* quota / privacy mode */ }
    emit('settings', settings);
    return settings;
  }

  function resetSettings() {
    var d = deepCopy(DEFAULTS);
    Object.keys(d).forEach(function (k) { settings[k] = d[k]; });
    return saveSettings();
  }

  /** Small persisted UI state (not part of the Settings contract). */
  function uiState(patch) {
    var st = {};
    try { st = JSON.parse(localStorage.getItem('pb.ui') || '{}') || {}; } catch (e) { st = {}; }
    if (patch) {
      Object.keys(patch).forEach(function (k) { st[k] = patch[k]; });
      try { localStorage.setItem('pb.ui', JSON.stringify(st)); } catch (e) { /* ignore */ }
    }
    return st;
  }

  function hashString(s) {
    var h = 2166136261 >>> 0;
    s = String(s || '');
    for (var i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619) >>> 0; }
    return h >>> 0;
  }

  // ---------- BPM helpers ----------
  var BPM_MIN = 40, BPM_MAX = 300;
  function isValidBpm(v) { return isNum(v) && v >= BPM_MIN && v <= BPM_MAX; }
  /** 120 → "120", 174.5 → "174.5", 123.456 → "123.46" */
  function formatBpm(v) {
    if (!isNum(v) || v <= 0) return '-';
    var r = Math.round(v * 100) / 100;
    return String(r);
  }

  // ---------- offset calibration (pure) ----------
  /**
   * taps, clicks: times in seconds on the same clock. Each tap is matched to the nearest click;
   * deviations beyond outlierMs are dropped. Returns null when fewer than minValid taps remain, else
   * {medianMs, spreadMs (standard deviation), suggestedMs (rounded median clamped to -300..300), used, dropped}.
   * Positive = the tap came after the click (→ positive audioOffsetMs).
   */
  function calibrateOffset(taps, clicks, opts) {
    opts = opts || {};
    var outlier = isNum(opts.outlierMs) ? opts.outlierMs : 200;
    var minValid = isNum(opts.minValid) ? opts.minValid : 10;
    if (!Array.isArray(taps) || !Array.isArray(clicks)) return null;
    var cl = clicks.filter(isNum);
    if (!cl.length) return null;
    var devs = [], dropped = 0;
    taps.forEach(function (t) {
      if (!isNum(t)) { dropped++; return; }
      var best = null;
      for (var i = 0; i < cl.length; i++) {
        var d = t - cl[i];
        if (best === null || Math.abs(d) < Math.abs(best)) best = d;
      }
      var ms = best * 1000;
      if (Math.abs(ms) > outlier) { dropped++; return; }
      devs.push(ms);
    });
    if (devs.length < Math.max(1, minValid)) return null;
    var s = devs.slice().sort(function (a, b) { return a - b; });
    var mid = s.length >> 1;
    var median = s.length % 2 ? s[mid] : (s[mid - 1] + s[mid]) / 2;
    var mean = devs.reduce(function (a, b) { return a + b; }, 0) / devs.length;
    var varc = devs.reduce(function (a, b) { return a + (b - mean) * (b - mean); }, 0) / devs.length;
    return {
      medianMs: Math.round(median * 10) / 10,
      spreadMs: Math.round(Math.sqrt(varc)),
      suggestedMs: clamp(Math.round(median), -300, 300),
      used: devs.length,
      dropped: dropped
    };
  }

  // ---------- chart export / import (pure) ----------
  var CHART_FORMAT = 'prisma-beat-chart';
  var CHART_MAX_BYTES = 5 * 1024 * 1024;
  var CHART_MAX_NOTES = 20000;
  var CHART_DIFFS = ['easy', 'normal', 'hard', 'expert'];
  var CHART_DIFF_LABEL = { easy: 'EASY', normal: 'NORMAL', hard: 'HARD', expert: 'EXPERT' };

  /** "아티스트 - 제목.pbchart.json" with characters that are unsafe in file names replaced. */
  function chartFileName(title, artist) {
    function clean(s) {
      return String(s == null ? '' : s).replace(/[\u0000-\u001f\u007f\\\/:*?"<>|]+/g, '_').replace(/\s+/g, ' ').trim();
    }
    var t = clean(title) || '제목 없음', a = clean(artist);
    var base = (a ? a + ' - ' : '') + t;
    if (base.length > 120) base = base.slice(0, 120);
    base = base.replace(/^[.\s]+|[.\s]+$/g, '') || 'chart';
    return base + '.pbchart.json';
  }

  /** Export object (no audio). analysis is the stored Analysis. */
  function makeChartExport(meta, analysis) {
    meta = meta || {};
    return {
      format: CHART_FORMAT,
      version: 1,
      title: String(meta.title || ''),
      artist: String(meta.artist || ''),
      duration: isNum(meta.duration) ? meta.duration : (analysis && isNum(analysis.duration) ? analysis.duration : 0),
      bpmOverride: isValidBpm(meta.bpmOverride) ? meta.bpmOverride : null,
      offsetMs: isNum(meta.offsetMs) ? meta.offsetMs : 0,
      analysis: analysis || null
    };
  }

  /**
   * Strictly validates an exported chart file (untrusted text). songDuration = duration of the song it is
   * imported into (notes must lie within songDuration + 1 s). Never throws.
   * → {ok:true, analysis (rebuilt from validated fields only), fileDuration} | {ok:false, error (Korean)}
   */
  function parseChartFile(text, songDuration) {
    function fail(msg) { return { ok: false, error: msg }; }
    if (typeof text !== 'string') return fail('파일을 읽을 수 없어요');
    if (text.length > CHART_MAX_BYTES) return fail('파일이 너무 커요 (5MB 이하만 가져올 수 있어요)');
    var obj;
    try { obj = JSON.parse(text); } catch (e) { return fail('JSON 형식이 아니에요'); }
    function isObj(o) { return !!o && typeof o === 'object' && !Array.isArray(o); }
    if (!isObj(obj) || obj.format !== CHART_FORMAT) return fail('PRISMA BEAT 채보 파일이 아니에요');
    if (obj.version !== 1) return fail('지원하지 않는 채보 파일 버전이에요');
    var an = obj.analysis;
    if (!isObj(an)) return fail('분석 데이터(analysis)가 없어요');
    var keys = ['bpm', 'offset', 'duration', 'previewStart'];
    for (var k = 0; k < keys.length; k++) {
      if (!isNum(an[keys[k]])) return fail('analysis.' + keys[k] + ' 값이 올바르지 않아요');
    }
    if (an.bpm <= 0 || an.bpm > 1000) return fail('BPM 값이 올바르지 않아요');
    if (an.duration <= 0) return fail('곡 길이(duration) 값이 올바르지 않아요');
    var dur = isNum(songDuration) && songDuration > 0 ? songDuration : an.duration;
    var limit = dur + 1;
    if (!isObj(an.charts)) return fail('채보 데이터(charts)가 없어요');
    var charts = {};
    for (var di = 0; di < CHART_DIFFS.length; di++) {
      var d = CHART_DIFFS[di], L = CHART_DIFF_LABEL[d];
      var c = an.charts[d];
      if (!isObj(c)) return fail(L + ' 채보가 없어요');
      if (!isNum(c.level) || c.level < 0 || c.level > 100) return fail(L + ' 채보의 레벨 값이 올바르지 않아요');
      if (!Array.isArray(c.notes)) return fail(L + ' 채보에 노트 목록이 없어요');
      if (c.notes.length > CHART_MAX_NOTES) return fail(L + ' 채보의 노트가 너무 많아요 (최대 20,000개)');
      var notes = new Array(c.notes.length), prev = -Infinity;
      for (var i = 0; i < c.notes.length; i++) {
        var n = c.notes[i], where = L + ' 채보 ' + (i + 1) + '번째 노트: ';
        if (!isObj(n)) return fail(where + '형식이 올바르지 않아요');
        if (!isNum(n.t) || n.t < 0) return fail(where + '시각(t)이 올바르지 않아요');
        if (n.t > limit) return fail(where + '시각이 곡 길이를 벗어나요');
        if (n.t < prev) return fail(L + ' 채보의 노트가 시간순으로 정렬되어 있지 않아요');
        prev = n.t;
        if (typeof n.lane !== 'number' || !isFinite(n.lane) || Math.floor(n.lane) !== n.lane || n.lane < 0 || n.lane > 5) return fail(where + '레인 번호가 올바르지 않아요 (0~5)');
        if (n.type !== 'tap' && n.type !== 'flick' && n.type !== 'hold') return fail(where + '노트 종류가 올바르지 않아요');
        var out = { t: n.t, lane: n.lane, type: n.type };
        if (n.type === 'hold') {
          if (!isNum(n.dur) || n.dur <= 0) return fail(where + '홀드 길이(dur)가 올바르지 않아요');
          if (n.t + n.dur > limit) return fail(where + '홀드가 곡 길이를 벗어나요');
          out.dur = n.dur;
        }
        notes[i] = out;
      }
      charts[d] = { version: 1, difficulty: d, level: c.level, notes: notes };
    }
    var analysis = {
      bpm: an.bpm,
      offset: an.offset,
      duration: dur,
      previewStart: clamp(an.previewStart, 0, dur),
      charts: charts
    };
    if (isNum(an.bpmAuto) && an.bpmAuto > 0) analysis.bpmAuto = an.bpmAuto;
    return { ok: true, analysis: analysis, fileDuration: an.duration };
  }

  PB.Core = {
    DEFAULTS: DEFAULTS,
    BPM_MIN: BPM_MIN, BPM_MAX: BPM_MAX,
    isValidBpm: isValidBpm, formatBpm: formatBpm,
    calibrateOffset: calibrateOffset,
    CHART_MAX_BYTES: CHART_MAX_BYTES,
    chartFileName: chartFileName, makeChartExport: makeChartExport, parseChartFile: parseChartFile,
    settings: settings,
    saveSettings: saveSettings,
    resetSettings: resetSettings,
    loadSettings: loadSettings,
    sanitizeSettings: sanitize,
    snapshot: function () { return deepCopy(settings); },
    uiState: uiState,
    on: on, off: off, emit: emit,
    clamp: clamp, escapeHtml: escapeHtml, formatTime: formatTime, formatScore: formatScore,
    formatInt: formatInt, parseFileName: parseFileName, keyLabel: keyLabel, hashString: hashString,
    DIFFS: ['easy', 'normal', 'hard', 'expert'],
    DIFF_LABEL: { easy: 'EASY', normal: 'NORMAL', hard: 'HARD', expert: 'EXPERT' },
    approachTime: function (speed) { return 0.35 + (12 - speed) * 0.2; }
  };
})();
