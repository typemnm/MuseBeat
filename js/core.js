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

  PB.Core = {
    DEFAULTS: DEFAULTS,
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
