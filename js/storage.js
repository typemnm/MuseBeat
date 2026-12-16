window.PB = window.PB || {};
(function () {
  'use strict';

  /*
   * IndexedDB 'prisma-beat'
   *   songs    : metadata only (fast listSongs)  {id,title,artist,bpm,bpmAuto,bpmOverride,duration,previewStart,levels,noteCounts,best,offsetMs,addedAt,fileName,fileType}
   *              bpmOverride: Number(40..300) | null — tempo forced on chart (re)generation; bpmAuto: analysis.bpmAuto | null
   *   audio    : {id, data:ArrayBuffer, type}  (raw file bytes; stored as ArrayBuffer for maximum compatibility, returned as Blob)
   *   analysis : {id, analysis}
   */
  var DB_NAME = 'prisma-beat';
  var DB_VERSION = 1;
  var STORES = ['songs', 'audio', 'analysis'];
  var DIFFS = ['easy', 'normal', 'hard', 'expert'];

  var dbPromise = null;
  var memory = null; // fallback when IndexedDB is unavailable

  function openDB() {
    if (dbPromise) return dbPromise;
    dbPromise = new Promise(function (resolve, reject) {
      if (!window.indexedDB) { reject(new Error('IndexedDB unavailable')); return; }
      var req;
      try { req = indexedDB.open(DB_NAME, DB_VERSION); } catch (e) { reject(e); return; }
      req.onupgradeneeded = function () {
        var db = req.result;
        STORES.forEach(function (s) {
          if (!db.objectStoreNames.contains(s)) db.createObjectStore(s, { keyPath: 'id' });
        });
      };
      req.onsuccess = function () {
        var db = req.result;
        db.onversionchange = function () { db.close(); };
        resolve(db);
      };
      req.onerror = function () { reject(req.error || new Error('IndexedDB open failed')); };
      req.onblocked = function () { /* another tab holds an old version; wait */ };
    }).catch(function (err) {
      console.warn('[PB.Storage] IndexedDB 사용 불가, 메모리 저장소로 대체:', err);
      memory = { songs: {}, audio: {}, analysis: {} };
      PB.Storage.persistent = false;
      return null;
    });
    return dbPromise;
  }

  function reqP(req) {
    return new Promise(function (resolve, reject) {
      req.onsuccess = function () { resolve(req.result); };
      req.onerror = function () { reject(req.error); };
    });
  }
  function txDone(tx) {
    return new Promise(function (resolve, reject) {
      tx.oncomplete = function () { resolve(); };
      tx.onerror = function () { reject(tx.error); };
      tx.onabort = function () { reject(tx.error || new Error('transaction aborted')); };
    });
  }

  function clone(o) { return o == null ? o : JSON.parse(JSON.stringify(o)); }

  function newId() {
    return 's' + Date.now().toString(36) + Math.floor(Math.random() * 1e9).toString(36);
  }

  function metaFromAnalysis(an) {
    var levels = {}, notes = {};
    DIFFS.forEach(function (d) {
      var c = an && an.charts && an.charts[d];
      levels[d] = c ? c.level : null;
      notes[d] = c && c.notes ? c.notes.length : 0;
    });
    return {
      bpm: an && typeof an.bpm === 'number' ? an.bpm : 0,
      bpmAuto: an && typeof an.bpmAuto === 'number' && isFinite(an.bpmAuto) ? an.bpmAuto : null,
      duration: an && typeof an.duration === 'number' ? an.duration : 0,
      previewStart: an && typeof an.previewStart === 'number' ? an.previewStart : 0,
      levels: levels,
      noteCounts: notes
    };
  }

  function validBpm(v) { return typeof v === 'number' && isFinite(v) && v >= 40 && v <= 300 ? v : null; }

  /** fills fields added after v1.0 so older records look like new ones */
  function normMeta(m) {
    if (!m) return m;
    m.bpmOverride = validBpm(m.bpmOverride);
    if (typeof m.bpmAuto !== 'number' || !isFinite(m.bpmAuto)) m.bpmAuto = null;
    return m;
  }

  function emptyBest() { var b = {}; DIFFS.forEach(function (d) { b[d] = null; }); return b; }

  function blobToArrayBuffer(blob) {
    if (!blob) return Promise.resolve(new ArrayBuffer(0));
    if (blob instanceof ArrayBuffer) return Promise.resolve(blob);
    if (blob.arrayBuffer) return blob.arrayBuffer();
    return new Promise(function (resolve, reject) {
      var fr = new FileReader();
      fr.onload = function () { resolve(fr.result); };
      fr.onerror = function () { reject(fr.error); };
      fr.readAsArrayBuffer(blob);
    });
  }

  // ---------- generic primitives (IDB or memory) ----------
  function getOne(store, id) {
    return openDB().then(function (db) {
      if (!db) return clone2(memory[store][id]);
      return reqP(db.transaction(store, 'readonly').objectStore(store).get(id));
    });
  }
  function clone2(rec) {
    if (!rec) return rec;
    var out = {};
    Object.keys(rec).forEach(function (k) { out[k] = rec[k] instanceof ArrayBuffer ? rec[k] : clone(rec[k]); });
    return out;
  }
  function putMany(map) { // {store: record}
    return openDB().then(function (db) {
      var stores = Object.keys(map);
      if (!db) { stores.forEach(function (s) { memory[s][map[s].id] = map[s]; }); return; }
      var tx = db.transaction(stores, 'readwrite');
      stores.forEach(function (s) { tx.objectStore(s).put(map[s]); });
      return txDone(tx);
    });
  }

  // ---------- public API ----------
  function addSong(opts) {
    opts = opts || {};
    var id = newId();
    var blob = opts.audioBlob;
    return blobToArrayBuffer(blob).then(function (buf) {
      var meta = metaFromAnalysis(opts.analysis);
      meta.id = id;
      meta.title = String(opts.title || '제목 없음');
      meta.artist = String(opts.artist || '');
      meta.best = emptyBest();
      meta.offsetMs = 0;
      meta.bpmOverride = validBpm(opts.bpmOverride);
      meta.addedAt = Date.now();
      meta.fileName = (blob && blob.name) || opts.fileName || '';
      meta.fileType = (blob && blob.type) || '';
      return putMany({
        songs: meta,
        audio: { id: id, data: buf, type: meta.fileType },
        analysis: { id: id, analysis: opts.analysis || null }
      });
    }).then(function () { return id; });
  }

  function listSongs() {
    return openDB().then(function (db) {
      if (!db) return Object.keys(memory.songs).map(function (k) { return clone(memory.songs[k]); });
      return reqP(db.transaction('songs', 'readonly').objectStore('songs').getAll());
    }).then(function (arr) {
      arr = (arr || []).map(normMeta);
      arr.sort(function (a, b) { return (a.addedAt || 0) - (b.addedAt || 0); });
      return arr;
    });
  }

  function getMeta(id) { return getOne('songs', id).then(normMeta); }

  function getAudioBlob(id) {
    return getOne('audio', id).then(function (rec) {
      if (!rec) return null;
      if (rec.data instanceof Blob) return rec.data;
      return new Blob([rec.data], { type: rec.type || '' });
    });
  }

  function getAnalysis(id) {
    return getOne('analysis', id).then(function (rec) { return rec ? rec.analysis : null; });
  }

  function getSong(id) {
    return Promise.all([getMeta(id), getAudioBlob(id), getAnalysis(id)]).then(function (r) {
      if (!r[0]) return null;
      var song = r[0];
      song.audioBlob = r[1];
      song.analysis = r[2];
      return song;
    });
  }

  /** patch may contain title, artist, offsetMs, bpmOverride (Number 40..300 | null), best, analysis (→ derived meta refreshed). */
  function updateSong(id, patch) {
    patch = patch || {};
    return getMeta(id).then(function (meta) {
      if (!meta) throw new Error('곡을 찾을 수 없습니다: ' + id);
      var writes = {};
      Object.keys(patch).forEach(function (k) {
        if (k === 'analysis' || k === 'audioBlob' || k === 'id') return;
        meta[k] = k === 'bpmOverride' ? validBpm(patch[k]) : clone(patch[k]);
      });
      if (patch.analysis) {
        var d = metaFromAnalysis(patch.analysis);
        Object.keys(d).forEach(function (k) { meta[k] = d[k]; });
        writes.analysis = { id: id, analysis: patch.analysis };
      }
      writes.songs = meta;
      var p = Promise.resolve();
      if (patch.audioBlob) {
        p = blobToArrayBuffer(patch.audioBlob).then(function (buf) {
          writes.audio = { id: id, data: buf, type: patch.audioBlob.type || meta.fileType || '' };
        });
      }
      return p.then(function () { return putMany(writes); }).then(function () { return clone(meta); });
    });
  }

  function deleteSong(id) {
    return openDB().then(function (db) {
      if (!db) { STORES.forEach(function (s) { delete memory[s][id]; }); return; }
      var tx = db.transaction(STORES, 'readwrite');
      STORES.forEach(function (s) { tx.objectStore(s).delete(id); });
      return txDone(tx);
    });
  }

  /** Keeps only the best score. Resolves {newBest:boolean, previous:best|null}. */
  function saveScore(id, difficulty, result) {
    return getMeta(id).then(function (meta) {
      if (!meta || !result) return { newBest: false, previous: null };
      meta.best = meta.best || emptyBest();
      var prev = meta.best[difficulty] || null;
      var score = Math.round(result.score || 0);
      var rec = {
        score: score,
        rank: result.rank,
        fullCombo: !!result.fullCombo,
        allPerfect: !!result.allPerfect,
        accuracy: result.accuracy,
        maxCombo: result.maxCombo,
        playedAt: Date.now()
      };
      var newBest = !prev || score > prev.score;
      if (newBest) {
        // full-combo flags stick once earned
        if (prev) { rec.fullCombo = rec.fullCombo || !!prev.fullCombo; rec.allPerfect = rec.allPerfect || !!prev.allPerfect; }
        meta.best[difficulty] = rec;
      } else if ((result.fullCombo && !prev.fullCombo) || (result.allPerfect && !prev.allPerfect)) {
        prev.fullCombo = prev.fullCombo || !!result.fullCombo;
        prev.allPerfect = prev.allPerfect || !!result.allPerfect;
      } else {
        return { newBest: false, previous: prev };
      }
      return putMany({ songs: meta }).then(function () { return { newBest: newBest, previous: prev }; });
    });
  }

  function clearAll() {
    return openDB().then(function (db) {
      if (!db) { memory = { songs: {}, audio: {}, analysis: {} }; return; }
      var tx = db.transaction(STORES, 'readwrite');
      STORES.forEach(function (s) { tx.objectStore(s).clear(); });
      return txDone(tx);
    });
  }

  PB.Storage = {
    persistent: true,
    ready: function () { return openDB().then(function (db) { return !!db; }); },
    addSong: addSong,
    listSongs: listSongs,
    getSong: getSong,
    getMeta: getMeta,
    getAudioBlob: getAudioBlob,
    getAnalysis: getAnalysis,
    updateSong: updateSong,
    deleteSong: deleteSong,
    saveScore: saveScore,
    clearAll: clearAll
  };
})();
