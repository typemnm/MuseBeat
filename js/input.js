window.PB = window.PB || {};
/*
 * PB.Input — 키보드(KeyboardEvent.code, 자동 반복 무시) + 포인터(선택) 입력을 레인 이벤트로 변환.
 *   var inp = PB.Input.create({
 *     keysTap:[6], keysFlick:[6],
 *     songTime: fn() → 현재 곡 시각(초),
 *     onPress(lane, kind:'tap'|'flick', t), onRelease(lane, t), onEscape(),
 *     pointerTarget: canvas (선택), laneAt: fn(clientX, clientY) → lane | -1
 *   });
 *   inp.isDown(lane) / inp.releaseAll() / inp.destroy()
 * 이벤트 시각은 e.timeStamp(performance 기준)와 현재 시각의 차이만큼 보정해 곡 시각으로 변환한다.
 */
(function () {
  'use strict';

  var LANES = 6;
  var FLICK_DIST = 28;      // px, 위로 스와이프 최소 거리
  var FLICK_TIME = 350;     // ms

  function keyLabel(code) {
    if (!code) return '';
    var m;
    if ((m = /^Key([A-Z])$/.exec(code))) return m[1];
    if ((m = /^Digit(\d)$/.exec(code))) return m[1];
    if ((m = /^Numpad(\d)$/.exec(code))) return 'N' + m[1];
    var map = {
      Semicolon: ';', Quote: "'", Comma: ',', Period: '.', Slash: '/', Backslash: '\\',
      BracketLeft: '[', BracketRight: ']', Minus: '-', Equal: '=', Backquote: '`',
      Space: '␣', ShiftLeft: 'LS', ShiftRight: 'RS', ControlLeft: 'LC', ControlRight: 'RC',
      AltLeft: 'LA', AltRight: 'RA', ArrowLeft: '←', ArrowRight: '→', ArrowUp: '↑', ArrowDown: '↓',
      Enter: '↵', Tab: '⇥', CapsLock: 'Caps', Backspace: '⌫',
      NumpadAdd: 'N+', NumpadSubtract: 'N-', NumpadMultiply: 'N*', NumpadDivide: 'N/', NumpadDecimal: 'N.', NumpadEnter: 'N↵'
    };
    if (map[code]) return map[code];
    return code.length > 4 ? code.slice(0, 4) : code;
  }

  function create(o) {
    var keysTap = (o.keysTap || []).slice(0, LANES);
    var keysFlick = (o.keysFlick || []).slice(0, LANES);
    var codeMap = {};   // code → {lane, kind}
    var i;
    for (i = 0; i < keysFlick.length; i++) if (keysFlick[i]) codeMap[keysFlick[i]] = { lane: i, kind: 'flick' };
    for (i = 0; i < keysTap.length; i++) if (keysTap[i]) codeMap[keysTap[i]] = { lane: i, kind: 'tap' }; // 탭 우선

    var downCodes = {};            // code → lane
    var laneCount = [0, 0, 0, 0, 0, 0];
    var pointers = {};             // pointerId → {lane, y0, t0, flicked}
    var alive = true;

    function evTime(e) {
      var now = o.songTime();
      var ts = e && e.timeStamp;
      if (ts && typeof performance !== 'undefined') {
        var d = (performance.now() - ts) / 1000;
        if (d > 0 && d < 0.25) now -= d;
      }
      return now;
    }

    function laneDown(lane, kind, t) {
      laneCount[lane]++;
      if (o.onPress) o.onPress(lane, kind, t);
    }
    function laneUp(lane, t) {
      if (laneCount[lane] <= 0) return;
      laneCount[lane]--;
      if (laneCount[lane] === 0 && o.onRelease) o.onRelease(lane, t);
    }

    function onKeyDown(e) {
      if (!alive) return;
      var code = e.code;
      if (code === 'Escape') {
        e.preventDefault();
        if (!e.repeat && o.onEscape) o.onEscape();
        return;
      }
      var m = codeMap[code];
      if (!m) return;
      e.preventDefault();
      if (e.repeat || downCodes[code] != null) return;
      downCodes[code] = m.lane;
      laneDown(m.lane, m.kind, evTime(e));
    }

    function onKeyUp(e) {
      if (!alive) return;
      var code = e.code;
      if (downCodes[code] == null) return;
      e.preventDefault();
      var lane = downCodes[code];
      delete downCodes[code];
      laneUp(lane, evTime(e));
    }

    function releaseAll() {
      var t = o.songTime();
      for (var c in downCodes) if (Object.prototype.hasOwnProperty.call(downCodes, c)) { var l = downCodes[c]; delete downCodes[c]; laneUp(l, t); }
      for (var p in pointers) if (Object.prototype.hasOwnProperty.call(pointers, p)) { var pl = pointers[p].lane; delete pointers[p]; laneUp(pl, t); }
    }

    function onBlur() { if (alive) releaseAll(); }

    /* --- pointer --- */
    var pt = o.pointerTarget;
    var prevTouchAction = null;
    function onPDown(e) {
      if (!alive || !o.laneAt) return;
      if (e.pointerType === 'mouse' && e.button !== 0) return;
      var lane = o.laneAt(e.clientX, e.clientY);
      if (lane < 0) return;
      e.preventDefault();
      try { pt.setPointerCapture(e.pointerId); } catch (err) {}
      pointers[e.pointerId] = { lane: lane, y0: e.clientY, t0: performance.now(), flicked: false };
      laneDown(lane, 'tap', evTime(e));
    }
    function onPMove(e) {
      var p = pointers[e.pointerId];
      if (!p || p.flicked) return;
      if (p.y0 - e.clientY >= FLICK_DIST && performance.now() - p.t0 <= FLICK_TIME) {
        p.flicked = true;
        if (o.onPress) o.onPress(p.lane, 'flick', evTime(e));
      }
    }
    function onPUp(e) {
      var p = pointers[e.pointerId];
      if (!p) return;
      delete pointers[e.pointerId];
      laneUp(p.lane, evTime(e));
    }

    window.addEventListener('keydown', onKeyDown, true);
    window.addEventListener('keyup', onKeyUp, true);
    window.addEventListener('blur', onBlur);
    if (pt) {
      prevTouchAction = pt.style.touchAction;
      pt.style.touchAction = 'none';
      pt.addEventListener('pointerdown', onPDown);
      pt.addEventListener('pointermove', onPMove);
      pt.addEventListener('pointerup', onPUp);
      pt.addEventListener('pointercancel', onPUp);
    }

    return {
      isDown: function (lane) { return laneCount[lane] > 0; },
      releaseAll: releaseAll,
      tapLabels: keysTap.map(keyLabel),
      flickLabels: keysFlick.map(keyLabel),
      destroy: function () {
        if (!alive) return;
        alive = false;
        window.removeEventListener('keydown', onKeyDown, true);
        window.removeEventListener('keyup', onKeyUp, true);
        window.removeEventListener('blur', onBlur);
        if (pt) {
          pt.removeEventListener('pointerdown', onPDown);
          pt.removeEventListener('pointermove', onPMove);
          pt.removeEventListener('pointerup', onPUp);
          pt.removeEventListener('pointercancel', onPUp);
          pt.style.touchAction = prevTouchAction || '';
        }
      }
    };
  }

  PB.Input = { create: create, keyLabel: keyLabel, LANES: LANES };
})();
