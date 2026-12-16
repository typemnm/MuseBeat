window.PB = window.PB || {};
/*
 * PB.Game — 게임 진행/판정/점수/일시정지. 시계는 AudioContext 기준.
 *   var game = PB.Game.create({ canvas, audioBuffer, chart, meta, settings, onFinish, onPauseChange });
 *   game.start(); game.pause(); game.resume(); game.destroy(); game._debug();
 */
(function () {
  'use strict';

  var LANES = 6;
  var W_PERFECT = 0.045, W_GREAT = 0.090, W_GOOD = 0.130;
  var MISS_SLACK = 0.02;          // 프레임/이벤트 순서 여유
  var HOLD_TAIL_LENIENCY = 0.150; // 끝 150ms 전부터는 떼도 인정
  var LEAD_IN = 2.0;
  var COUNTDOWN = 3.0;
  var END_PAD = 1.5;
  var WEIGHT = { perfect: 1, great: 0.7, good: 0.4, miss: 0 };

  function num(v, d) { v = +v; return isFinite(v) ? v : d; }
  function clamp(v, a, b) { return v < a ? a : v > b ? b : v; }

  function rankOf(score) {
    return score >= 990000 ? 'SS' : score >= 950000 ? 'S' : score >= 900000 ? 'A' :
      score >= 800000 ? 'B' : score >= 700000 ? 'C' : 'D';
  }

  function normalizeChart(chart) {
    var src = (chart && chart.notes) || [];
    var out = [];
    for (var i = 0; i < src.length; i++) {
      var n = src[i];
      if (!n) continue;
      var t = num(n.t, NaN), lane = n.lane | 0;
      if (!isFinite(t) || lane < 0 || lane >= LANES) continue;
      var type = n.type === 'flick' ? 'flick' : n.type === 'hold' ? 'hold' : 'tap';
      var dur = type === 'hold' ? num(n.dur, 0) : 0;
      if (type === 'hold' && dur < 0.1) { type = 'tap'; dur = 0; }
      out.push({
        id: 0, t: t, lane: lane, type: type, dur: dur, end: t + dur,
        head: null,      // 머리 판정: 'perfect'|'great'|'good'|'miss'
        tail: null,      // hold 꼬리 판정
        holding: false,  // hold 진행 중
        done: false,     // 모든 판정 완료
        hitAt: 0, missAt: 0, releasedAt: 0
      });
    }
    out.sort(function (a, b) { return a.t - b.t || a.lane - b.lane; });
    for (var k = 0; k < out.length; k++) out[k].id = k;
    return out;
  }

  // 노트 시각들로부터 박 위상 추정 (meta.offset이 없을 때 비트 라인용)
  function estimatePhase(notes, beat) {
    if (!notes.length || !(beat > 0)) return 0;
    var sx = 0, sy = 0;
    for (var i = 0; i < notes.length; i++) {
      var a = (notes[i].t / beat) * Math.PI * 2;
      sx += Math.cos(a); sy += Math.sin(a);
    }
    var ph = Math.atan2(sy, sx) / (Math.PI * 2) * beat;
    return ((ph % beat) + beat) % beat;
  }

  function Game(o) {
    var self = this;
    o = o || {};
    this.opts = o;
    this.canvas = o.canvas;
    this.buffer = o.audioBuffer || null;
    this.meta = o.meta || {};
    var s = o.settings || {};
    this.settings = s;
    this.autoplay = !!s.autoplay;
    this.easyFlick = !!s.easyFlick;
    this.hitSound = s.hitSound !== false;
    this.offsetSec = clamp(num(s.audioOffsetMs, 0), -1000, 1000) / 1000;
    if (PB.Audio.setVolumes && (s.musicVolume != null || s.sfxVolume != null)) {
      PB.Audio.setVolumes({ music: s.musicVolume, sfx: s.sfxVolume });
    }
    var speed = clamp(num(s.noteSpeed, 8), 1, 12);
    this.approach = 0.35 + (12 - speed) * 0.2;

    this.notes = normalizeChart(o.chart);
    this.laneNotes = [];
    for (var l = 0; l < LANES; l++) this.laneNotes.push([]);
    var total = 0, lastEnd = 0;
    for (var i = 0; i < this.notes.length; i++) {
      var n = this.notes[i];
      this.laneNotes[n.lane].push(n);
      total += n.type === 'hold' ? 2 : 1;
      if (n.end > lastEnd) lastEnd = n.end;
    }
    this.laneHead = [0, 0, 0, 0, 0, 0];
    this.activeHold = [null, null, null, null, null, null];
    this.total = total;
    this.lastEnd = lastEnd;
    var audioDur = this.buffer ? this.buffer.duration : 0;
    this.audioDur = audioDur;
    if (this.notes.length) this.finishAt = Math.max(lastEnd + END_PAD, Math.min(audioDur + 0.3, lastEnd + 5));
    else this.finishAt = Math.max(audioDur + 0.3, 1);

    var bpm = num(this.meta.bpm, 0);
    this.beatLen = bpm >= 30 && bpm <= 400 ? 60 / bpm : 0;
    this.beatPhase = this.meta.offset != null ? num(this.meta.offset, 0) : estimatePhase(this.notes, this.beatLen);

    this.counts = { perfect: 0, great: 0, good: 0, miss: 0 };
    this.combo = 0; this.maxCombo = 0; this.weighted = 0; this.judged = 0;
    this.early = 0; this.late = 0;
    this.result = null;

    this.state = 'ready';
    this.startCtx = 0;       // 오디오 위치 0이 재생되는 ctx 시각
    this.pausedSong = -LEAD_IN;
    this.resumeAt = 0;
    this.source = null;
    this.sourceGain = null;
    this.holdGraceUntil = -1e9;
    this.autoDown = [0, 0, 0, 0, 0, 0]; // autoplay 가상 누름 (해제 시각)
    this.lastClock = -1e9;
    this.raf = 0;
    this.finishedFired = false;
    this.clearShown = false;

    var labels = { tap: [], flick: [] };
    this.input = PB.Input.create({
      keysTap: s.keysTap || ['KeyS', 'KeyD', 'KeyF', 'KeyJ', 'KeyK', 'KeyL'],
      keysFlick: s.keysFlick || ['KeyW', 'KeyE', 'KeyR', 'KeyU', 'KeyI', 'KeyO'],
      songTime: function () { return self.songTime(); },
      onPress: function (lane, kind, t) { self._press(lane, kind, t); },
      onRelease: function (lane, t) { self._release(lane, t); },
      onEscape: function () { self._toggle(); },
      pointerTarget: this.canvas,
      laneAt: function (x, y) { return self.renderer ? self.renderer.laneAt(x, y) : -1; }
    });
    labels.tap = this.input.tapLabels; labels.flick = this.input.flickLabels;

    this.renderer = PB.Render.create(this.canvas, {
      lanes: LANES,
      tapLabels: labels.tap,
      flickLabels: labels.flick,
      meta: this.meta,
      bgDim: clamp(num(s.bgDim, 0.5), 0, 1),
      autoplay: this.autoplay
    });

    this.view = {
      songTime: -LEAD_IN, approach: this.approach, notes: this.notes, drawFrom: 0,
      state: 'ready', score: 0, combo: 0, autoplay: this.autoplay, progress: 0,
      laneDown: [false, false, false, false, false, false], holding: [false, false, false, false, false, false],
      countdown: -1, beatLen: this.beatLen, beatPhase: this.beatPhase,
      clear: null, accuracy: 100, leadIn: LEAD_IN
    };

    this._onVis = function () { if (document.hidden) self.pause(); };
    document.addEventListener('visibilitychange', this._onVis);

    this._loop = function () { self._frame(); };
    this.raf = requestAnimationFrame(this._loop);
  }

  var G = Game.prototype;

  /* ---------------- clock ---------------- */
  G._ctxNow = function () {
    var ctx = PB.Audio.ctx;
    if (!ctx) return 0;
    var t;
    var ts = ctx.getOutputTimestamp ? ctx.getOutputTimestamp() : null;
    if (ts && ts.performanceTime > 0 && ts.contextTime > 0) {
      t = ts.contextTime + (performance.now() - ts.performanceTime) / 1000;
      // 출력 타임스탬프가 이상하면 currentTime 기준으로 대체
      var ct = ctx.currentTime;
      if (t > ct + 0.05 || t < ct - 0.5) t = ct - (ctx.outputLatency || ctx.baseLatency || 0);
    } else {
      t = ctx.currentTime - (ctx.outputLatency || ctx.baseLatency || 0);
    }
    if (t < this.lastClock && this.lastClock - t < 0.05) t = this.lastClock; // 단조 증가 보정
    this.lastClock = t;
    return t;
  };

  G.songTime = function () {
    var st = this.state;
    if (st === 'ready' || st === 'starting') return -LEAD_IN;
    if (st === 'paused') return this.pausedSong;
    var raw = this._ctxNow() - this.startCtx - this.offsetSec;
    if (st === 'countdown') return Math.max(this.pausedSong, raw);
    return raw;
  };

  /* ---------------- playback ---------------- */
  G._startSource = function (audioPos, when) {
    // audioPos: when 시각에 재생될 오디오 위치(음수면 그만큼 늦게 시작)
    var ctx = PB.Audio.ctx;
    this._stopSource();
    this.startCtx = when - audioPos;
    if (!this.buffer || audioPos >= this.buffer.duration) return;
    var src = ctx.createBufferSource();
    src.buffer = this.buffer;
    var g = ctx.createGain();
    g.gain.value = 1;
    src.connect(g); g.connect(PB.Audio.musicBus);
    if (audioPos >= 0) src.start(when, audioPos);
    else src.start(when - audioPos, 0);
    this.source = src; this.sourceGain = g;
  };

  G._stopSource = function (fade) {
    var src = this.source, g = this.sourceGain;
    this.source = null; this.sourceGain = null;
    if (!src) return;
    var ctx = PB.Audio.ctx;
    try {
      if (fade && ctx) {
        var t = ctx.currentTime;
        g.gain.cancelScheduledValues(t);
        g.gain.setValueAtTime(g.gain.value, t);
        g.gain.linearRampToValueAtTime(0, t + fade);
        src.stop(t + fade + 0.05);
        setTimeout(function () { try { g.disconnect(); } catch (e) {} }, (fade + 0.2) * 1000);
      } else {
        src.stop(0);
        g.disconnect();
      }
    } catch (e) { /* ignore */ }
  };

  G.start = function () {
    var self = this;
    if (this.state !== 'ready') return;
    this.state = 'starting';
    function begin(ctx) {
      if (self.state !== 'starting') return;
      if (PB.Audio.stopPreview) PB.Audio.stopPreview();
      var when = ctx.currentTime + 0.05;
      self.lastClock = -1e9;
      self._startSource(-LEAD_IN, when);
      self.state = 'playing';
    }
    var ctx = PB.Audio.ctx;
    if (ctx && ctx.state === 'running') begin(ctx);
    else PB.Audio.ensure().then(begin, function (e) { console.error(e); });
  };

  G.pause = function () {
    var st = this.state;
    if (st !== 'playing' && st !== 'countdown') return;
    if (st === 'playing') this.pausedSong = this.songTime();
    this._stopSource();
    this.state = 'paused';
    this.renderer.setPaused(true);
    this._notifyPause(true);
  };

  G.resume = function () {
    if (this.state !== 'paused') return;
    var ctx = PB.Audio.ctx;
    if (!ctx) return;
    if (ctx.state === 'suspended' && ctx.resume) ctx.resume();
    this.resumeAt = ctx.currentTime + COUNTDOWN;
    this.lastClock = -1e9;
    this._startSource(this.pausedSong + this.offsetSec, this.resumeAt);
    this.state = 'countdown';
    this.renderer.setPaused(false);
    this._notifyPause(false);
  };

  G._toggle = function () {
    if (this.state === 'playing' || this.state === 'countdown') this.pause();
    else if (this.state === 'paused') this.resume();
  };

  G._notifyPause = function (p) {
    var cb = this.opts.onPauseChange;
    if (cb) { try { cb(p); } catch (e) { console.error(e); } }
  };

  G.destroy = function () {
    if (this.state === 'destroyed') return;
    this.state = 'destroyed';
    cancelAnimationFrame(this.raf);
    this._stopSource();
    this.input.destroy();
    this.renderer.destroy();
    document.removeEventListener('visibilitychange', this._onVis);
  };

  /* ---------------- judgement ---------------- */
  G._sfx = function (name) { if (this.hitSound) PB.Audio.sfx(name); };

  G._record = function (j, note, part, delta) {
    // part: 'head' | 'tail'
    this.counts[j]++;
    this.judged++;
    this.weighted += WEIGHT[j];
    if (j === 'miss') {
      if (this.combo >= 10 && this.hitSound) PB.Audio.sfx('miss');
      this.combo = 0;
    } else {
      this.combo++;
      if (this.combo > this.maxCombo) this.maxCombo = this.combo;
      if (j !== 'perfect' && delta != null) { if (delta < 0) this.early++; else this.late++; }
    }
    var timing = 0;
    if (j === 'great' || j === 'good') timing = delta < 0 ? -1 : 1;
    this.renderer.judge(note.lane, j, part === 'tail' ? 'holdEnd' : note.type, timing, this.combo);
  };

  G._judgeHead = function (note, delta) {
    var a = Math.abs(delta);
    var j = a <= W_PERFECT ? 'perfect' : a <= W_GREAT ? 'great' : 'good';
    note.head = j;
    note.hitAt = note.t + delta;
    this._record(j, note, 'head', delta);
    if (note.type === 'hold') {
      var prev = this.activeHold[note.lane];
      if (prev) this._endHold(prev, note.hitAt >= prev.end - HOLD_TAIL_LENIENCY, note.hitAt);
      note.holding = true;
      this.activeHold[note.lane] = note;
      this._sfx('holdStart');
    } else {
      note.done = true;
      if (note.type === 'flick') this._sfx('flick');
    }
  };

  G._missHead = function (note, t) {
    note.head = 'miss';
    note.missAt = t;
    this._record('miss', note, 'head', null);
    if (note.type === 'hold') {
      note.tail = 'miss';
      this._record('miss', note, 'tail', null);
    }
    note.done = true;
  };

  G._endHold = function (note, ok, t) {
    note.holding = false;
    note.done = true;
    note.releasedAt = t;
    note.tail = ok ? 'perfect' : 'miss';
    if (this.activeHold[note.lane] === note) this.activeHold[note.lane] = null;
    this._record(note.tail, note, 'tail', null);
    if (ok) this._sfx('holdEnd');
  };

  G._press = function (lane, kind, t) {
    if (this.state !== 'playing') return;
    this.renderer.press(lane, kind);
    if (kind === 'tap') this._sfx('tap');
    if (this.autoplay) return;
    var list = this.laneNotes[lane];
    for (var i = this.laneHead[lane]; i < list.length; i++) {
      var n = list[i];
      if (n.head !== null) continue;
      var d = t - n.t;
      if (d < -W_GOOD) return;          // 아직 판정 창 밖(이른 입력) — 소비 안 함
      if (d > W_GOOD) continue;         // 이미 지나감(곧 MISS 처리)
      // 판정 창 내 가장 이른 미판정 노트
      if (n.type === 'flick') {
        if (kind !== 'flick' && !(this.easyFlick && kind === 'tap')) return; // 탭 키로 플릭 → 무시
      } else if (kind !== 'tap') {
        return;                         // 플릭 키로 탭/홀드 → 무시
      }
      this._judgeHead(n, d);
      return;
    }
  };

  G._release = function (lane, t) {
    if (this.state !== 'playing' || this.autoplay) return;
    var h = this.activeHold[lane];
    if (!h) return;
    this._endHold(h, t >= h.end - HOLD_TAIL_LENIENCY, t);
  };

  G._update = function (now) {
    var auto = this.autoplay;
    for (var lane = 0; lane < LANES; lane++) {
      var list = this.laneNotes[lane];
      // 판정 끝난 노트 건너뛰기
      var hi = this.laneHead[lane];
      while (hi < list.length && list[hi].head !== null) hi++;
      this.laneHead[lane] = hi;
      for (var i = hi; i < list.length; i++) {
        var n = list[i];
        if (n.head !== null) continue;
        if (auto) {
          if (n.t <= now) {
            this._judgeHead(n, 0);
            this.renderer.press(lane, n.type === 'flick' ? 'flick' : 'tap');
            if (n.type !== 'flick') this._sfx('tap');
            this.autoDown[lane] = n.type === 'hold' ? n.end : n.t + 0.08;
            continue;
          }
          break;
        }
        if (now - n.t > W_GOOD + MISS_SLACK) { this._missHead(n, now); continue; }
        break;
      }
      var h = this.activeHold[lane];
      if (h) {
        if (now >= h.end) this._endHold(h, true, h.end);
        else if (!auto && !this.input.isDown(lane) && now > this.holdGraceUntil) {
          this._endHold(h, now >= h.end - HOLD_TAIL_LENIENCY, now);
        }
      }
    }
  };

  G._score = function () {
    if (!this.total) return 0;
    return Math.round(1e6 * (0.9 * this.weighted / this.total + 0.1 * this.maxCombo / this.total));
  };

  G._buildResult = function () {
    // 남은 미판정 노트는 MISS
    for (var i = 0; i < this.notes.length; i++) {
      var n = this.notes[i];
      if (n.head === null) this._missHead(n, n.t);
      else if (n.holding) this._endHold(n, true, n.end);
    }
    var score = this._score();
    var c = this.counts;
    return {
      score: score,
      maxCombo: this.maxCombo,
      totalNotes: this.total,
      counts: { perfect: c.perfect, great: c.great, good: c.good, miss: c.miss },
      accuracy: this.total ? Math.round(10000 * this.weighted / this.total) / 100 : 100,
      rank: rankOf(score),
      fullCombo: this.total > 0 && c.miss === 0,
      allPerfect: this.total > 0 && c.perfect === this.total,
      early: this.early,
      late: this.late
    };
  };

  /* ---------------- frame ---------------- */
  G._frame = function () {
    if (this.state === 'destroyed') return;
    this.raf = requestAnimationFrame(this._loop);
    var st = this.state;
    var now = this.songTime();
    var v = this.view;

    if (st === 'countdown') {
      var remain = this.resumeAt - this._ctxNow();
      if (remain <= 0) {
        this.state = st = 'playing';
        now = this.songTime();
        this.holdGraceUntil = now + 0.3;
        v.countdown = -1;
      } else v.countdown = remain;
    } else v.countdown = -1;

    if (st === 'playing') {
      this._update(now);
      if (!this.clearShown && this.judged >= this.total && this.total > 0 && now > this.lastEnd) {
        this.clearShown = true;
        var c = this.counts;
        v.clear = c.perfect === this.total ? 'ALL PERFECT' : c.miss === 0 ? 'FULL COMBO' : 'CLEAR';
        this.renderer.banner(v.clear);
      }
      if (now >= this.finishAt) this._finish();
    }

    // view 갱신
    v.songTime = now;
    v.state = this.state;
    v.score = this._score();
    v.combo = this.combo;
    v.accuracy = this.judged ? 100 * this.weighted / Math.max(1, this.judged) : 100;
    var dur = Math.max(this.lastEnd, this.audioDur, 1);
    v.progress = clamp(now / dur, 0, 1);
    for (var l = 0; l < LANES; l++) {
      var hold = this.activeHold[l];
      v.holding[l] = !!hold;
      v.laneDown[l] = this.autoplay ? (now <= this.autoDown[l] && now >= 0) : this.input.isDown(l);
    }
    this.renderer.frame(v);
  };

  G._finish = function () {
    if (this.finishedFired) return;
    this.finishedFired = true;
    this.result = this._buildResult();
    this.state = 'finished';
    this._stopSource(0.8);
    var cb = this.opts.onFinish, r = this.result;
    if (cb) { try { cb(r); } catch (e) { console.error(e); } }
  };

  G._debug = function () {
    var st = this.state;
    var t = this.songTime();
    return {
      songTime: t,
      score: this._score(),
      combo: this.combo,
      maxCombo: this.maxCombo,
      counts: { perfect: this.counts.perfect, great: this.counts.great, good: this.counts.good, miss: this.counts.miss },
      state: st === 'playing' && t < 0 ? 'leadin' : st,
      total: this.total,
      early: this.early, late: this.late,
      result: this.result,
      notes: this.notes.map(function (n) { return { t: n.t, lane: n.lane, type: n.type, head: n.head, tail: n.tail }; })
    };
  };

  PB.Game = {
    create: function (opts) { return new Game(opts); },
    WINDOWS: { perfect: W_PERFECT, great: W_GREAT, good: W_GOOD },
    LEAD_IN: LEAD_IN
  };
})();
