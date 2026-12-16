window.PB = window.PB || {};
(function () {
  'use strict';

  // =====================================================================
  //  small helpers
  // =====================================================================
  var C; // PB.Core, bound at init (call-time reference)
  var DIFFS = ['easy', 'normal', 'hard', 'expert'];
  var DIFF_LABEL = { easy: 'EASY', normal: 'NORMAL', hard: 'HARD', expert: 'EXPERT' };
  var JUDGES = [
    { key: 'perfect', label: 'PERFECT', color: '#ffe45c' },
    { key: 'great', label: 'GREAT', color: '#4de8ff' },
    { key: 'good', label: 'GOOD', color: '#7dffb8' },
    { key: 'miss', label: 'MISS', color: '#8d93b5' }
  ];
  var RANK_ORDER = ['D', 'C', 'B', 'A', 'S', 'SS'];

  function $(sel, root) { return (root || document).querySelector(sel); }
  function $all(sel, root) { return Array.prototype.slice.call((root || document).querySelectorAll(sel)); }
  function esc(s) { return C.escapeHtml(s); }
  function h(tag, cls, html) {
    var el = document.createElement(tag);
    if (cls) el.className = cls;
    if (html != null) el.innerHTML = html;
    return el;
  }
  function diffColorVar(d) { return 'var(--c-' + d + ')'; }
  function hueOf(song) { return C.hashString((song.title || '') + '|' + (song.artist || '') + '|' + song.id) % 360; }
  function artistText(a) { return a ? a : '아티스트 미상'; }

  // ---------- safe module access (other agents' modules, resolved at call time) ----------
  function audioApi() { return window.PB && PB.Audio ? PB.Audio : null; }
  function sfx(name) {
    var A = audioApi();
    if (!A || typeof A.sfx !== 'function' || !A.ctx) return;
    try { A.sfx(name); } catch (e) { /* ignore */ }
  }
  var audioUnlocked = false;
  function ensureAudio() {
    var A = audioApi();
    if (!A || typeof A.ensure !== 'function') return Promise.resolve(null);
    try {
      return Promise.resolve(A.ensure()).then(function (ctx) { applyVolumes(); return ctx; }, function (e) {
        console.warn('[UI] PB.Audio.ensure 실패', e); return null;
      });
    } catch (e) { return Promise.resolve(null); }
  }
  function unlockAudio() {
    if (audioUnlocked) return;
    audioUnlocked = true;
    ensureAudio();
  }
  function applyVolumes() {
    var A = audioApi();
    if (A && typeof A.setVolumes === 'function') {
      try { A.setVolumes({ music: C.settings.musicVolume, sfx: C.settings.sfxVolume }); } catch (e) { /* ignore */ }
    }
  }
  function stopPreview() {
    previewToken++;
    var A = audioApi();
    if (A && typeof A.stopPreview === 'function') { try { A.stopPreview(); } catch (e) { /* ignore */ } }
  }

  // =====================================================================
  //  decoded AudioBuffer cache (3 most recent songs)
  // =====================================================================
  var bufCache = []; // [{id, buf}] most recent first
  var bufPending = {};
  function cachePut(id, buf) {
    bufCache = bufCache.filter(function (e) { return e.id !== id; });
    bufCache.unshift({ id: id, buf: buf });
    if (bufCache.length > 3) bufCache.length = 3;
  }
  function cacheGet(id) {
    for (var i = 0; i < bufCache.length; i++) {
      if (bufCache[i].id === id) { var e = bufCache[i]; bufCache.splice(i, 1); bufCache.unshift(e); return e.buf; }
    }
    return null;
  }
  function cacheDrop(id) { bufCache = bufCache.filter(function (e) { return e.id !== id; }); }
  function decodeArrayBuffer(ab) {
    var A = audioApi();
    if (!A || typeof A.decode !== 'function') return Promise.reject(new Error('오디오 모듈을 찾을 수 없습니다'));
    return ensureAudio().then(function () { return A.decode(ab); });
  }
  function loadBuffer(id) {
    var hit = cacheGet(id);
    if (hit) return Promise.resolve(hit);
    if (bufPending[id]) return bufPending[id];
    var p = PB.Storage.getAudioBlob(id).then(function (blob) {
      if (!blob) throw new Error('음원 데이터를 찾을 수 없습니다');
      return blob.arrayBuffer();
    }).then(decodeArrayBuffer).then(function (buf) {
      cachePut(id, buf);
      delete bufPending[id];
      return buf;
    }, function (err) { delete bufPending[id]; throw err; });
    bufPending[id] = p;
    return p;
  }

  // =====================================================================
  //  background: drifting prism shards (canvas, ~30fps, paused in play)
  // =====================================================================
  var BG = (function () {
    var canvas, ctx, W = 0, H = 0, dpr = 1, shards = [], stars = [], running = false, last = 0, raf = 0;
    var mx = 0, my = 0, tmx = 0, tmy = 0;
    var COLORS = ['77,232,255', '255,95,168', '255,228,92', '138,125,255', '125,255,184', '238,243,255'];
    function rnd(a, b) { return a + Math.random() * (b - a); }
    function makeShard(initial) {
      var size = rnd(18, 120) * (W / 1600 + 0.4);
      return {
        x: rnd(-0.05, 1.05) * W,
        y: initial ? rnd(-0.1, 1.1) * H : H + size * 1.5,
        s: size,
        r: rnd(0, Math.PI * 2),
        vr: rnd(-0.12, 0.12),
        vx: rnd(-6, 6),
        vy: -rnd(4, 16),
        depth: rnd(0.2, 1),
        c: COLORS[(Math.random() * COLORS.length) | 0],
        a: rnd(0.05, 0.16),
        squash: rnd(0.55, 1.05),
        glint: rnd(0, 10)
      };
    }
    function resize() {
      dpr = Math.min(window.devicePixelRatio || 1, 1.5);
      W = window.innerWidth; H = window.innerHeight;
      canvas.width = Math.round(W * dpr); canvas.height = Math.round(H * dpr);
      var nShards = Math.round(14 + (W * H) / 90000);
      shards = []; for (var i = 0; i < nShards; i++) shards.push(makeShard(true));
      stars = [];
      var nStars = Math.round((W * H) / 9000);
      for (var j = 0; j < nStars; j++) stars.push({ x: Math.random() * W, y: Math.random() * H * 0.95, r: rnd(0.4, 1.4), p: rnd(0, 6.28), sp: rnd(0.4, 1.6) });
    }
    function frame(ts) {
      if (!running) return;
      raf = requestAnimationFrame(frame);
      var dt = (ts - last) / 1000;
      if (dt < 1 / 32) return; // ~30fps is plenty for a slow ambient layer
      if (dt > 0.2) dt = 0.2;
      last = ts;
      mx += (tmx - mx) * 0.05; my += (tmy - my) * 0.05;
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.clearRect(0, 0, W, H);
      var t = ts / 1000;
      // stars
      for (var i = 0; i < stars.length; i++) {
        var st = stars[i];
        var a = 0.25 + 0.55 * (0.5 + 0.5 * Math.sin(t * st.sp + st.p));
        ctx.fillStyle = 'rgba(238,243,255,' + a.toFixed(3) + ')';
        ctx.fillRect(st.x - mx * 4, st.y - my * 4, st.r, st.r);
      }
      // shards
      ctx.globalCompositeOperation = 'lighter';
      for (var k = 0; k < shards.length; k++) {
        var s = shards[k];
        s.x += s.vx * dt; s.y += s.vy * dt; s.r += s.vr * dt;
        if (s.y < -s.s * 2 || s.x < -s.s * 3 || s.x > W + s.s * 3) { shards[k] = makeShard(false); continue; }
        var px = s.x - mx * 30 * s.depth, py = s.y - my * 20 * s.depth;
        ctx.save();
        ctx.translate(px, py);
        ctx.rotate(s.r);
        ctx.scale(1, s.squash);
        var g = ctx.createLinearGradient(0, -s.s, 0, s.s * 0.6);
        g.addColorStop(0, 'rgba(' + s.c + ',' + (s.a * 1.6).toFixed(3) + ')');
        g.addColorStop(1, 'rgba(' + s.c + ',0)');
        ctx.beginPath();
        ctx.moveTo(0, -s.s);
        ctx.lineTo(s.s * 0.87, s.s * 0.5);
        ctx.lineTo(-s.s * 0.87, s.s * 0.5);
        ctx.closePath();
        ctx.fillStyle = g;
        ctx.fill();
        var gl = 0.5 + 0.5 * Math.sin(t * 0.7 + s.glint);
        ctx.strokeStyle = 'rgba(255,255,255,' + (s.a * (0.6 + gl * 1.4)).toFixed(3) + ')';
        ctx.lineWidth = 1;
        ctx.stroke();
        ctx.restore();
      }
      ctx.globalCompositeOperation = 'source-over';
    }
    return {
      init: function (cv) {
        canvas = cv; ctx = cv.getContext('2d');
        resize();
        window.addEventListener('resize', resize);
        window.addEventListener('pointermove', function (e) {
          tmx = e.clientX / (W || 1) - 0.5; tmy = e.clientY / (H || 1) - 0.5;
        }, { passive: true });
      },
      setRunning: function (on) {
        if (on === running) return;
        running = on;
        if (on) { last = performance.now(); raf = requestAnimationFrame(frame); } else cancelAnimationFrame(raf);
      }
    };
  })();

  // =====================================================================
  //  procedural jacket art (deterministic per song)
  // =====================================================================
  function mulberry32(a) {
    return function () {
      a |= 0; a = a + 0x6D2B79F5 | 0;
      var t = Math.imul(a ^ a >>> 15, 1 | a);
      t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t;
      return ((t ^ t >>> 14) >>> 0) / 4294967296;
    };
  }
  /**
   * Original per-song cover: a faceted gem seen face-on (n-gon crown/star facets + table),
   * a cluster of translucent shards behind it and concentric "beat" rings. Everything varies by seed:
   * hue pair, gem side count/rotation/size, facet colouring, shard layout, ring count/spacing.
   */
  function drawJacket(canvas, song) {
    var ctx = canvas.getContext('2d');
    var W = canvas.width, H = canvas.height;
    var seed = C.hashString((song.title || '') + '|' + (song.artist || '') + '|' + song.id);
    var R = mulberry32(seed);
    var hA = hueOf(song);
    var hB = (hA + 45 + Math.floor(R() * 150)) % 360;
    function hsla(h, s, l, a) { return 'hsla(' + Math.round(h) + ',' + s + '%,' + l + '%,' + a.toFixed(3) + ')'; }
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.globalCompositeOperation = 'source-over';
    // backdrop
    var g = ctx.createLinearGradient(0, 0, W * (0.6 + R() * 0.4), H);
    g.addColorStop(0, 'hsl(' + hA + ',50%,17%)');
    g.addColorStop(1, 'hsl(' + hB + ',55%,8%)');
    ctx.fillStyle = g; ctx.fillRect(0, 0, W, H);
    for (var i = 0; i < 40; i++) {
      ctx.fillStyle = 'rgba(255,255,255,' + (0.12 + R() * 0.5).toFixed(2) + ')';
      var sr = (R() * 1.4 + 0.4) * W / 320;
      ctx.fillRect(R() * W, R() * H, sr, sr);
    }
    var cx = W * (0.38 + R() * 0.24), cy = H * (0.38 + R() * 0.24);
    var gemR = W * (0.22 + R() * 0.07);
    var bloom = ctx.createRadialGradient(cx, cy, 0, cx, cy, W * 0.6);
    bloom.addColorStop(0, hsla(hA, 90, 62, 0.32));
    bloom.addColorStop(1, hsla(hB, 90, 50, 0));
    ctx.fillStyle = bloom; ctx.fillRect(0, 0, W, H);

    // concentric beat rings
    var rings = 2 + Math.floor(R() * 4);
    var step = gemR * (0.32 + R() * 0.3);
    ctx.lineWidth = Math.max(1, W / 200);
    for (var k = 0; k < rings; k++) {
      var rr = gemR * 1.25 + k * step;
      ctx.beginPath(); ctx.arc(cx, cy, rr, 0, Math.PI * 2);
      ctx.strokeStyle = hsla(k % 2 ? hB : hA, 90, 75, 0.5 * (1 - k / (rings + 1)));
      if (R() < 0.35) ctx.setLineDash([W / 80, W / 50]); else ctx.setLineDash([]);
      ctx.stroke();
    }
    ctx.setLineDash([]);

    // shard cluster (overlapping translucent quads/triangles around the gem)
    ctx.globalCompositeOperation = 'lighter';
    var shards = 5 + Math.floor(R() * 5);
    for (var j = 0; j < shards; j++) {
      var ang = R() * Math.PI * 2, dist = gemR * (0.6 + R() * 1.5);
      var sx = cx + Math.cos(ang) * dist, sy = cy + Math.sin(ang) * dist;
      var sz = gemR * (0.35 + R() * 0.8), rot = R() * Math.PI * 2, nv = R() < 0.5 ? 3 : 4;
      var hh = R() < 0.5 ? hA : hB;
      ctx.save(); ctx.translate(sx, sy); ctx.rotate(rot);
      ctx.beginPath();
      for (var v = 0; v < nv; v++) {
        var va = v / nv * Math.PI * 2, vr = sz * (0.55 + R() * 0.45);
        if (v === 0) ctx.moveTo(Math.cos(va) * vr, Math.sin(va) * vr); else ctx.lineTo(Math.cos(va) * vr, Math.sin(va) * vr);
      }
      ctx.closePath();
      var sg = ctx.createLinearGradient(-sz, -sz, sz, sz);
      sg.addColorStop(0, hsla(hh, 90, 72, 0.1 + R() * 0.22));
      sg.addColorStop(1, hsla(hh, 90, 60, 0.02));
      ctx.fillStyle = sg; ctx.fill();
      ctx.strokeStyle = 'rgba(255,255,255,' + (0.1 + R() * 0.2).toFixed(2) + ')';
      ctx.lineWidth = Math.max(1, W / 260); ctx.stroke();
      ctx.restore();
    }

    // faceted gem, face-on
    ctx.globalCompositeOperation = 'source-over';
    var n = 5 + Math.floor(R() * 4);           // 5..8 sides
    var rot0 = -Math.PI / 2 + (R() < 0.5 ? 0 : Math.PI / n);
    var inner = 0.45 + R() * 0.15;
    var O = [], I = [];
    for (var q = 0; q < n; q++) {
      var a1 = rot0 + q / n * Math.PI * 2, a2 = a1 + (R() - 0.5) * 0.25; // table aligned with the girdle → pinwheel step-cut facets
      O.push([cx + Math.cos(a1) * gemR, cy + Math.sin(a1) * gemR]);
      I.push([cx + Math.cos(a2) * gemR * inner, cy + Math.sin(a2) * gemR * inner]);
    }
    function poly(pts, fill, stroke) {
      ctx.beginPath(); ctx.moveTo(pts[0][0], pts[0][1]);
      for (var z = 1; z < pts.length; z++) ctx.lineTo(pts[z][0], pts[z][1]);
      ctx.closePath();
      if (fill) { ctx.fillStyle = fill; ctx.fill(); }
      if (stroke) { ctx.strokeStyle = stroke; ctx.stroke(); }
    }
    ctx.save();
    ctx.shadowColor = hsla(hA, 90, 65, 0.6); ctx.shadowBlur = gemR * 0.5;
    poly(O, 'rgba(10,12,40,0.6)');
    ctx.restore();
    ctx.lineWidth = Math.max(1, W / 220);
    ctx.lineJoin = 'round';
    var lightAng = R() * Math.PI * 2;
    for (var c = 0; c < n; c++) {
      var c1 = (c + 1) % n;
      var mid = rot0 + (c + 0.5) / n * Math.PI * 2;
      var lit = 0.5 + 0.5 * Math.cos(mid - lightAng);
      var hue = c % 2 ? hB : hA;
      poly([O[c], O[c1], I[c1]], hsla(hue, 85, 42 + lit * 32, 0.6 + lit * 0.32), 'rgba(255,255,255,0.55)');
      poly([O[c], I[c1], I[c]], hsla(hue, 70, 78 + lit * 15, 0.18 + lit * 0.4), 'rgba(255,255,255,0.5)');
    }
    var tg = ctx.createRadialGradient(cx - gemR * 0.15, cy - gemR * 0.2, 0, cx, cy, gemR * inner * 1.2);
    tg.addColorStop(0, 'rgba(255,255,255,0.95)');
    tg.addColorStop(0.6, hsla(hA, 90, 85, 0.6));
    tg.addColorStop(1, hsla(hB, 80, 65, 0.45));
    poly(I, tg, 'rgba(255,255,255,0.7)');
    ctx.lineWidth = Math.max(1.5, W / 120);
    poly(O, null, 'rgba(255,255,255,0.9)');
    // sparkle
    var gx = O[0][0] + (cx - O[0][0]) * 0.2 - gemR * 0.35, gy = O[0][1] + gemR * 0.3, gs = gemR * 0.16;
    ctx.fillStyle = 'rgba(255,255,255,0.95)';
    ctx.beginPath();
    ctx.moveTo(gx, gy - gs); ctx.lineTo(gx + gs * 0.25, gy - gs * 0.25); ctx.lineTo(gx + gs, gy); ctx.lineTo(gx + gs * 0.25, gy + gs * 0.25);
    ctx.lineTo(gx, gy + gs); ctx.lineTo(gx - gs * 0.25, gy + gs * 0.25); ctx.lineTo(gx - gs, gy); ctx.lineTo(gx - gs * 0.25, gy - gs * 0.25);
    ctx.closePath(); ctx.fill();
    // vignette
    var vg = ctx.createRadialGradient(W / 2, H / 2, W * 0.3, W / 2, H / 2, W * 0.75);
    vg.addColorStop(0, 'rgba(0,0,0,0)'); vg.addColorStop(1, 'rgba(0,0,0,0.45)');
    ctx.fillStyle = vg; ctx.fillRect(0, 0, W, H);
  }

  // =====================================================================
  //  state
  // =====================================================================
  var state = {
    screen: null,
    songs: [],
    sel: 0,
    diff: 'normal',
    sort: 'added',
    settingsReturn: 'title',
    capture: null,
    play: null,       // {songId, diff, meta, analysis, buffer, game, token, paused}
    lastPlay: null,
    jobs: null
  };
  var screens = {};
  var modalStack = [];
  var previewToken = 0, previewTimer = 0;
  var gameToken = 0;
  var transTimer = 0;

  // =====================================================================
  //  toasts & modals
  // =====================================================================
  function toast(msg, kind, ms) {
    var root = $('#toast-root');
    var el = h('div', 'toast' + (kind ? ' ' + kind : ''));
    el.textContent = msg;
    root.appendChild(el);
    while (root.children.length > 3) root.removeChild(root.firstChild);
    setTimeout(function () {
      el.classList.add('out');
      setTimeout(function () { if (el.parentNode) el.parentNode.removeChild(el); }, 240);
    }, ms || 2600);
  }

  /**
   * openModal({title, sub, body (html|Node), buttons:[{label, value, primary, danger, close:true}], wide,
   *            closable, onKey(e)->bool, onButton(value, modal)->false to keep open, focus: selector})
   * returns modal {el, panel, close(value), done: Promise(value)}
   */
  function openModal(o) {
    var back = h('div', 'modal-backdrop');
    var panel = h('div', 'modal glass' + (o.wide ? ' wide' : ''));
    panel.setAttribute('role', 'dialog');
    var head = h('div', 'modal-head', '<h2>' + esc(o.title || '') + '</h2>' + (o.sub ? '<span class="modal-sub">' + esc(o.sub) + '</span>' : ''));
    panel.appendChild(head);
    var body = h('div', 'modal-body');
    if (o.body instanceof Node) body.appendChild(o.body); else if (o.body != null) body.innerHTML = o.body;
    panel.appendChild(body);
    var actions = h('div', 'modal-actions');
    panel.appendChild(actions);
    back.appendChild(panel);
    $('#modal-root').appendChild(back);

    var resolveFn;
    var modal = {
      el: back, panel: panel, body: body, actions: actions,
      closable: o.closable !== false,
      onKey: o.onKey || null,
      done: new Promise(function (r) { resolveFn = r; }),
      closed: false,
      close: function (value) {
        if (modal.closed) return;
        modal.closed = true;
        var i = modalStack.indexOf(modal);
        if (i >= 0) modalStack.splice(i, 1);
        back.classList.add('closing');
        setTimeout(function () { if (back.parentNode) back.parentNode.removeChild(back); }, 170);
        if (o.onClose) { try { o.onClose(value); } catch (e) { console.error(e); } }
        resolveFn(value);
        restoreFocusAfterModal();
      },
      setButtons: function (buttons) {
        actions.innerHTML = '';
        (buttons || []).forEach(function (b) {
          var btn = h('button', 'btn' + (b.primary ? ' btn-primary' : '') + (b.danger ? ' btn-danger' : ''), esc(b.label));
          btn.setAttribute('data-nav', '');
          if (b.id) btn.id = b.id;
          if (b.disabled) btn.disabled = true;
          btn.addEventListener('click', function () {
            sfx(b.value === false || b.value == null ? 'uiBack' : 'uiSelect');
            var keep = o.onButton ? o.onButton(b.value, modal) : true;
            if (keep !== false && b.close !== false) modal.close(b.value);
          });
          actions.appendChild(btn);
        });
      }
    };
    modal.setButtons(o.buttons);
    back.addEventListener('pointerdown', function (e) {
      if (e.target === back && modal.closable) { sfx('uiBack'); modal.close(null); }
    });
    wireHoverFocus(panel);
    modalStack.push(modal);
    setTimeout(function () {
      var f = (o.focus && panel.querySelector(o.focus)) || panel.querySelector('.btn-primary[data-nav]') || panel.querySelector('[data-nav]');
      if (f && !modal.closed) f.focus();
    }, 30);
    return modal;
  }

  function restoreFocusAfterModal() {
    var top = modalStack[modalStack.length - 1];
    if (top) {
      var f = top.panel.querySelector('[data-nav]');
      if (f) f.focus();
    } else if (document.activeElement && document.activeElement !== document.body) {
      document.activeElement.blur();
    }
  }

  /** focusCancel: start with 취소 focused (default for danger) so a stray Enter does not confirm */
  function confirmDialog(title, html, okLabel, danger, focusCancel) {
    var m = openModal({
      title: title, body: html,
      buttons: [
        { label: '취소', value: false },
        { label: okLabel || '확인', value: true, primary: !danger, danger: !!danger }
      ],
      focus: danger || focusCancel ? '.modal-actions .btn:first-child' : null
    });
    return m.done.then(function (v) { return v === true; });
  }

  // =====================================================================
  //  keyboard navigation (spatial) for menu-like layers
  // =====================================================================
  function navItems(root) {
    return $all('[data-nav]', root).filter(function (el) {
      return !el.disabled && el.offsetParent !== null && getComputedStyle(el).visibility !== 'hidden';
    });
  }
  function spatialMove(root, dir, wrap) {
    var items = navItems(root);
    if (!items.length) return false;
    var cur = document.activeElement;
    if (items.indexOf(cur) < 0) { items[0].focus(); sfx('uiMove'); return true; }
    var r0 = cur.getBoundingClientRect();
    var cx = r0.left + r0.width / 2, cy = r0.top + r0.height / 2;
    var best = null, bestScore = Infinity;
    items.forEach(function (el) {
      if (el === cur) return;
      var r = el.getBoundingClientRect();
      var x = r.left + r.width / 2, y = r.top + r.height / 2;
      var dx = x - cx, dy = y - cy, main, cross;
      if (dir === 'up') { main = -dy; cross = dx; }
      else if (dir === 'down') { main = dy; cross = dx; }
      else if (dir === 'left') { main = -dx; cross = dy; }
      else { main = dx; cross = dy; }
      if (main <= 4) return;
      var score = main + Math.abs(cross) * 2.2;
      if (score < bestScore) { bestScore = score; best = el; }
    });
    if (!best && wrap && (dir === 'up' || dir === 'down')) {
      best = dir === 'down' ? items[0] : items[items.length - 1];
      if (best === cur) best = null;
    }
    if (best) {
      best.focus();
      if (best.scrollIntoView) best.scrollIntoView({ block: 'nearest' });
      sfx('uiMove');
      return true;
    }
    return false;
  }
  var ARROW = { ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right' };

  /** Generic handling for a menu layer. Returns true if handled. */
  function navKey(e, root, opts) {
    opts = opts || {};
    var ae = document.activeElement;
    var inText = ae && ae.tagName === 'INPUT' && ae.type === 'text';
    if (ARROW[e.key]) {
      if (inText && (e.key === 'ArrowLeft' || e.key === 'ArrowRight')) return false;
      e.preventDefault();
      if ((e.key === 'ArrowLeft' || e.key === 'ArrowRight') && ae && ae.__adjust) {
        ae.__adjust(e.key === 'ArrowLeft' ? -1 : 1, e.shiftKey);
        return true;
      }
      spatialMove(root, ARROW[e.key], opts.wrap);
      return true;
    }
    if (e.key === 'Enter' || (e.key === ' ' && !inText)) {
      if (inText) {
        if (e.key === 'Enter' && opts.onSubmit) { e.preventDefault(); opts.onSubmit(); return true; }
        return false;
      }
      if (ae && root.contains(ae) && ae.hasAttribute('data-nav')) {
        e.preventDefault();
        if (!e.repeat) {
          if (ae.__activate) ae.__activate(); else ae.click();
        }
        return true;
      }
      if (opts.onEnter) { e.preventDefault(); if (!e.repeat) opts.onEnter(); return true; }
      var first = navItems(root)[0];
      if (first) { e.preventDefault(); first.focus(); return true; }
    }
    return false;
  }

  function wireHoverFocus(root) {
    // pointermove (not pointerover): an element appearing under a resting cursor must not steal keyboard focus
    root.addEventListener('pointermove', function (e) {
      if (e.pointerType !== 'mouse' || (!e.movementX && !e.movementY)) return;
      var t = e.target.closest && e.target.closest('[data-nav]');
      if (t && root.contains(t) && document.activeElement !== t && !t.disabled && !(document.activeElement && document.activeElement.tagName === 'INPUT')) {
        t.focus({ preventScroll: true });
      }
    });
  }

  // =====================================================================
  //  screens
  // =====================================================================
  function show(name, dir) {
    var prev = state.screen;
    if (prev === name) return;
    clearTimeout(transTimer);
    Object.keys(screens).forEach(function (k) {
      screens[k].classList.remove('anim-in-fwd', 'anim-in-back', 'anim-out-fwd', 'anim-out-back');
    });
    var back = dir === 'back';
    if (prev && screens[prev]) {
      screens[prev].classList.remove('active');
      if (dir !== 'none') screens[prev].classList.add(back ? 'anim-out-back' : 'anim-out-fwd');
      if (onLeave[prev]) onLeave[prev](name);
    }
    var el = screens[name];
    el.classList.add('active');
    if (dir !== 'none') el.classList.add(back ? 'anim-in-back' : 'anim-in-fwd');
    transTimer = setTimeout(function () {
      Object.keys(screens).forEach(function (k) {
        screens[k].classList.remove('anim-in-fwd', 'anim-in-back', 'anim-out-fwd', 'anim-out-back');
      });
    }, 270);
    state.screen = name;
    document.body.classList.toggle('playing', name === 'play');
    document.body.setAttribute('data-screen', name);
    BG.setRunning(name !== 'play');
    if (document.activeElement && document.activeElement !== document.body) document.activeElement.blur();
    if (onEnter[name]) onEnter[name](prev);
  }

  var onEnter = {
    title: function () {
      updateTitleCount();
      setTimeout(function () { var b = $('#title-menu [data-act="play"]'); if (b && state.screen === 'title') b.focus({ preventScroll: true }); }, 40);
    },
    select: function () {
      renderSongList();
      schedulePreview(150);
    },
    settings: function () {
      renderSettings();
      setTimeout(function () { var r = $('#settings-body [data-nav]'); if (r && state.screen === 'settings') r.focus({ preventScroll: true }); }, 40);
    },
    result: function () { },
    play: function () { }
  };
  var onLeave = {
    select: function (next) { if (next !== 'select') stopPreview(); },
    settings: function () { cancelCapture(); closeCalibration(); },
    play: function () { closePause(true); }
  };

  // =====================================================================
  //  title
  // =====================================================================
  function updateTitleCount() {
    var n = state.songs.length;
    $('#title-libcount').textContent = n ? '라이브러리 ' + n + '곡' : '라이브러리가 비어 있어요 · 음원 파일을 끌어다 놓아 시작하세요';
  }
  function titleAction(act) {
    if (act === 'play') { sfx('uiSelect'); show('select'); }
    else if (act === 'add') { sfx('uiSelect'); pickFiles(); }
    else if (act === 'settings') { sfx('uiSelect'); openSettings('title'); }
  }
  function titleKey(e) {
    if (navKey(e, screens.title, { wrap: true, onEnter: function () { titleAction('play'); } })) return;
    if (e.code === 'KeyA' && !e.repeat) { titleAction('add'); }
  }

  // =====================================================================
  //  song select
  // =====================================================================
  function sortSongs(list) {
    var arr = list.slice();
    if (state.sort === 'title') arr.sort(function (a, b) { return String(a.title).localeCompare(String(b.title), 'ko'); });
    else if (state.sort === 'artist') arr.sort(function (a, b) {
      return String(a.artist || '￿').localeCompare(String(b.artist || '￿'), 'ko') || String(a.title).localeCompare(String(b.title), 'ko');
    });
    else arr.sort(function (a, b) { return (a.addedAt || 0) - (b.addedAt || 0); });
    return arr;
  }
  var SORT_LABEL = { added: '추가순', title: '제목순', artist: '아티스트순' };

  function refreshLibrary(selectId) {
    return PB.Storage.listSongs().then(function (list) {
      var curId = selectId || (currentSong() && currentSong().id) || C.uiState().songId;
      state.songs = sortSongs(list);
      var idx = state.songs.findIndex(function (s) { return s.id === curId; });
      state.sel = idx >= 0 ? idx : Math.min(state.sel, Math.max(0, state.songs.length - 1));
      updateTitleCount();
      if (state.screen === 'select') renderSongList();
      return state.songs;
    });
  }
  function currentSong() { return state.songs[state.sel] || null; }

  function cardRightHtml(song) {
    var lv = song.levels ? song.levels[state.diff] : null;
    var best = song.best ? song.best[state.diff] : null;
    return '<span class="lv-chip" style="--dc:' + diffColorVar(state.diff) + '"><small>' + DIFF_LABEL[state.diff] + '</small><b>' + (lv == null ? '-' : lv) + '</b></span>' +
      (best ? '<span class="mini-rank rk-' + best.rank + '">' + esc(best.rank) + '</span>' : '<span class="mini-rank none">-</span>');
  }

  function renderSongList() {
    var scr = screens.select;
    var list = $('#song-list');
    var empty = state.songs.length === 0;
    scr.classList.toggle('empty', empty);
    $('#select-count').textContent = empty ? '' : state.songs.length + '곡';
    $('#btn-sort').classList.toggle('hidden', empty);
    $('#btn-sort').textContent = '정렬: ' + SORT_LABEL[state.sort];
    list.innerHTML = '';
    if (empty) return;
    var frag = document.createDocumentFragment();
    state.songs.forEach(function (song, i) {
      var li = h('li', 'song-card' + (i === state.sel ? ' selected' : ''));
      li.style.setProperty('--hue', hueOf(song));
      li.setAttribute('role', 'option');
      li.dataset.index = i;
      li.dataset.id = song.id;
      li.innerHTML = '<canvas class="card-art" width="96" height="96"></canvas><div class="card-text"><div class="card-title">' + esc(song.title) +
        '</div><div class="card-artist">' + esc(artistText(song.artist)) + '</div></div><div class="card-right">' + cardRightHtml(song) + '</div>';
      drawJacket(li.querySelector('.card-art'), song);
      frag.appendChild(li);
    });
    list.appendChild(frag);
    renderDetail();
    scrollToSelected(false);
  }

  function updateCardsForDiff() {
    $all('#song-list .song-card').forEach(function (li) {
      var song = state.songs[+li.dataset.index];
      if (song) li.querySelector('.card-right').innerHTML = cardRightHtml(song);
    });
  }

  function scrollToSelected(smooth) {
    var list = $('#song-list');
    var li = list.children[state.sel];
    if (!li) return;
    var top = li.offsetTop - list.clientHeight / 2 + li.offsetHeight / 2;
    if (list.scrollTo) list.scrollTo({ top: Math.max(0, top), behavior: smooth ? 'smooth' : 'auto' });
    else list.scrollTop = top;
  }

  function select(i, opts) {
    opts = opts || {};
    if (!state.songs.length) return;
    var n = state.songs.length;
    i = opts.wrap ? ((i % n) + n) % n : Math.max(0, Math.min(n - 1, i));
    if (i === state.sel && !opts.force) return;
    var list = $('#song-list');
    var old = list.children[state.sel];
    if (old) old.classList.remove('selected');
    state.sel = i;
    var li = list.children[i];
    if (li) li.classList.add('selected');
    C.uiState({ songId: state.songs[i].id });
    renderDetail();
    scrollToSelected(true);
    if (!opts.silent) sfx('uiMove');
    schedulePreview(320);
  }

  function setDiff(d, silent) {
    if (DIFFS.indexOf(d) < 0 || d === state.diff) return;
    state.diff = d;
    C.uiState({ diff: d });
    if (!silent) sfx('uiMove');
    renderDetail();
    updateCardsForDiff();
  }

  function renderDetail() {
    var song = currentSong();
    if (!song) return;
    $('#detail-title').textContent = song.title;
    $('#detail-artist').textContent = artistText(song.artist);
    drawJacket($('#detail-jacket'), song);
    var notes = song.noteCounts && song.noteCounts[state.diff];
    var chips = (C.isValidBpm(song.bpmOverride)
      ? '<span class="chip warn bpm-ovr" title="채보 생성에 수동 지정한 BPM을 사용해요">BPM <b>' + esc(C.formatBpm(song.bpmOverride)) + '</b> · 수동</span>'
      : '<span class="chip">BPM <b>' + (song.bpm ? Math.round(song.bpm) : '-') + '</b></span>') +
      '<span class="chip">길이 <b>' + C.formatTime(song.duration) + '</b></span>' +
      (notes ? '<span class="chip">노트 <b>' + C.formatInt(notes) + '</b></span>' : '') +
      (song.offsetMs ? '<span class="chip warn">곡 오프셋 <b>' + (song.offsetMs > 0 ? '+' : '') + song.offsetMs + 'ms</b></span>' : '');
    $('#detail-chips').innerHTML = chips;

    var tabs = $('#diff-tabs');
    tabs.innerHTML = '';
    DIFFS.forEach(function (d) {
      var lv = song.levels ? song.levels[d] : null;
      var t = h('div', 'diff-tab' + (d === state.diff ? ' active' : '') + (lv == null ? ' missing' : ''));
      t.style.setProperty('--dc', diffColorVar(d));
      t.setAttribute('role', 'tab');
      t.dataset.diff = d;
      t.innerHTML = '<div><span class="dt-name">' + DIFF_LABEL[d] + '</span><span class="dt-lv"><small>Lv</small>' + (lv == null ? '-' : lv) + '</span></div>';
      tabs.appendChild(t);
    });

    var best = song.best ? song.best[state.diff] : null;
    var box = $('#best-box');
    if (best) {
      box.innerHTML = '<div class="best-rank rk-' + best.rank + '">' + esc(best.rank) + '</div>' +
        '<div><div class="best-label">최고 기록</div><div class="best-score">' + C.formatScore(best.score) + '</div>' +
        '<div class="best-meta">' + (best.allPerfect ? '<span class="badge ap">ALL PERFECT</span>' : best.fullCombo ? '<span class="badge fc">FULL COMBO</span>' : '') +
        (best.accuracy != null ? '<span class="badge dim">정확도 ' + Number(best.accuracy).toFixed(2) + '%</span>' : '') + '</div></div>' +
        '<div></div>';
    } else {
      box.innerHTML = '<div class="best-rank rk-D" style="opacity:.35">-</div><div><div class="best-label">최고 기록</div><div class="best-score none">아직 기록이 없어요</div></div><div></div>';
    }
    renderDetailFoot();
  }

  function renderDetailFoot() {
    var s = C.settings;
    var off = s.audioOffsetMs;
    $('#detail-foot').innerHTML = '<span>노트 속도 <b>' + s.noteSpeed.toFixed(1) + '</b></span>' +
      '<span>오디오 오프셋 <b>' + (off > 0 ? '+' : '') + off + 'ms</b></span>' +
      (s.easyFlick ? '<span><b>간편 플릭</b></span>' : '') +
      (s.autoplay ? '<span style="color:var(--lemon)"><b style="color:var(--lemon)">오토플레이 켜짐</b> · 기록 저장 안 됨</span>' : '');
  }

  function schedulePreview(delay) {
    clearTimeout(previewTimer);
    var token = ++previewToken;
    previewTimer = setTimeout(function () {
      var song = currentSong();
      if (!song || state.screen !== 'select' || token !== previewToken) return;
      loadBuffer(song.id).then(function (buf) {
        if (token !== previewToken || state.screen !== 'select' || currentSong() !== song) return;
        var A = audioApi();
        if (A && typeof A.preview === 'function' && A.ctx) {
          try { A.preview(buf, song.previewStart || 0); } catch (e) { console.warn(e); }
        }
      }, function (err) { console.warn('[UI] 미리듣기 실패', err); });
    }, delay);
  }

  function cycleSort() {
    var order = ['added', 'title', 'artist'];
    state.sort = order[(order.indexOf(state.sort) + 1) % order.length];
    C.uiState({ sort: state.sort });
    var cur = currentSong();
    state.songs = sortSongs(state.songs);
    state.sel = cur ? state.songs.indexOf(cur) : 0;
    sfx('uiMove');
    renderSongList();
    toast('정렬: ' + SORT_LABEL[state.sort]);
  }

  var wheelAcc = 0, wheelTime = 0;
  function onListWheel(e) {
    if (state.screen !== 'select' || modalStack.length) return;
    e.preventDefault();
    wheelAcc += e.deltaMode === 1 ? e.deltaY * 30 : e.deltaY;
    var now = performance.now();
    if (Math.abs(wheelAcc) >= 50 && now - wheelTime > 45) {
      select(state.sel + (wheelAcc > 0 ? 1 : -1));
      wheelAcc = 0; wheelTime = now;
    }
  }

  function selectKey(e) {
    var n = state.songs.length;
    switch (e.code) {
      case 'ArrowUp': e.preventDefault(); if (n) select(state.sel - 1, { wrap: !e.repeat }); return;
      case 'ArrowDown': e.preventDefault(); if (n) select(state.sel + 1, { wrap: !e.repeat }); return;
      case 'PageUp': e.preventDefault(); select(state.sel - 5); return;
      case 'PageDown': e.preventDefault(); select(state.sel + 5); return;
      case 'Home': e.preventDefault(); select(0); return;
      case 'End': e.preventDefault(); select(n - 1); return;
      case 'ArrowLeft': e.preventDefault(); setDiff(DIFFS[Math.max(0, DIFFS.indexOf(state.diff) - 1)]); return;
      case 'ArrowRight': e.preventDefault(); setDiff(DIFFS[Math.min(3, DIFFS.indexOf(state.diff) + 1)]); return;
      case 'Enter': case 'NumpadEnter':
        e.preventDefault();
        if (e.repeat) return;
        if (n) startSelected(); else { sfx('uiSelect'); pickFiles(); }
        return;
      case 'Tab': e.preventDefault(); if (n) cycleSort(); return;
      case 'KeyM': case 'ContextMenu': e.preventDefault(); if (n && !e.repeat) openSongMenu(); return;
      case 'KeyA': if (!e.repeat) { sfx('uiSelect'); pickFiles(); } return;
      case 'Escape': case 'Backspace': e.preventDefault(); sfx('uiBack'); show('title', 'back'); return;
    }
  }

  // =====================================================================
  //  per-song menu
  // =====================================================================
  function openSongMenu() {
    var song = currentSong();
    if (!song) return;
    sfx('uiSelect');
    var list = h('div', 'menu-list');
    var items = [
      { act: 'edit', label: '정보 편집', desc: '제목 · 아티스트' },
      { act: 'offset', label: '곡별 오프셋', desc: (song.offsetMs > 0 ? '+' : '') + (song.offsetMs || 0) + ' ms' },
      { act: 'bpm', label: 'BPM 조정', desc: 'BPM ' + C.formatBpm(song.bpm) + (C.isValidBpm(song.bpmOverride) ? ' · 수동 지정' : ' · 자동 감지') },
      { act: 'regen', label: '채보 재생성', desc: '음원을 다시 분석' },
      { act: 'export', label: '채보 내보내기', desc: 'JSON 파일로 저장' },
      { act: 'import', label: '채보 가져오기', desc: 'JSON 파일에서 불러오기' },
      { act: 'delete', label: '곡 삭제', desc: '되돌릴 수 없음' }
    ];
    items.forEach(function (it) {
      var b = h('button', 'btn' + (it.act === 'delete' ? ' btn-danger' : ''), esc(it.label) + '<span class="mi-desc">' + esc(it.desc) + '</span>');
      b.setAttribute('data-nav', '');
      b.dataset.act = it.act;
      list.appendChild(b);
    });
    var m = openModal({
      title: '곡 메뉴', sub: song.title, body: list,
      buttons: [{ label: '닫기', value: null }]
    });
    list.addEventListener('click', function (e) {
      var b = e.target.closest('[data-act]');
      if (!b) return;
      sfx('uiSelect');
      var act = b.dataset.act;
      m.close('act');
      setTimeout(function () {
        if (act === 'edit') openEditInfo(song);
        else if (act === 'offset') openSongOffset(song);
        else if (act === 'bpm') openBpmModal(song);
        else if (act === 'regen') regenerateChart(song);
        else if (act === 'export') exportChart(song);
        else if (act === 'import') pickChartFile(song);
        else if (act === 'delete') deleteSongFlow(song);
      }, 60);
    });
  }

  function openEditInfo(song) {
    var form = h('div', '', '<div class="field"><label for="ed-title">제목</label><input type="text" id="ed-title" data-nav maxlength="200" spellcheck="false"></div>' +
      '<div class="field"><label for="ed-artist">아티스트</label><input type="text" id="ed-artist" data-nav maxlength="200" spellcheck="false"></div>');
    form.querySelector('#ed-title').value = song.title || '';
    form.querySelector('#ed-artist').value = song.artist || '';
    var m = openModal({
      title: '정보 편집', body: form, focus: '#ed-title',
      buttons: [{ label: '취소', value: null }, { label: '저장', value: 'save', primary: true }],
      onButton: function (v) { if (v === 'save') { save(); return false; } },
      onKey: function (e) {
        return navKey(e, m.panel, { onSubmit: save });
      }
    });
    function save() {
      var title = form.querySelector('#ed-title').value.trim();
      var artist = form.querySelector('#ed-artist').value.trim();
      if (!title) { toast('제목을 입력해 주세요', 'err'); form.querySelector('#ed-title').focus(); return; }
      PB.Storage.updateSong(song.id, { title: title, artist: artist }).then(function () {
        m.close('saved');
        toast('곡 정보를 저장했어요', 'ok');
        return refreshLibrary(song.id);
      }).catch(function (err) { console.error(err); toast('저장하지 못했어요: ' + err.message, 'err'); });
    }
  }

  function openSongOffset(song) {
    var val = song.offsetMs || 0;
    var body = h('div', '', '<p style="margin:0">이 곡에만 추가로 적용되는 오프셋입니다. 전체 오디오 오프셋(' +
      (C.settings.audioOffsetMs > 0 ? '+' : '') + C.settings.audioOffsetMs + 'ms)에 더해집니다.<br>양수일수록 노트 판정이 늦어집니다.</p>' +
      '<div class="offset-ctl"><button class="btn" data-nav data-d="-10">−10</button><div class="offset-big" id="off-val"></div><button class="btn" data-nav data-d="10">+10</button></div>' +
      '<div class="offset-ctl" style="margin-top:.4rem"><button class="btn btn-sm" data-nav data-d="-1">−1</button><button class="btn btn-sm btn-ghost" data-nav data-d="0">0으로</button><button class="btn btn-sm" data-nav data-d="1">+1</button></div>');
    function paint() { body.querySelector('#off-val').innerHTML = (val > 0 ? '+' : '') + val + '<small>ms</small>'; }
    paint();
    body.addEventListener('click', function (e) {
      var b = e.target.closest('[data-d]');
      if (!b) return;
      var d = +b.dataset.d;
      val = d === 0 ? 0 : C.clamp(val + d, -300, 300);
      sfx('uiMove'); paint();
    });
    var m = openModal({
      title: '곡별 오프셋', sub: song.title, body: body,
      buttons: [{ label: '취소', value: null }, { label: '저장', value: 'save', primary: true }],
      onKey: function (e) {
        if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
          e.preventDefault();
          val = C.clamp(val + (e.key === 'ArrowLeft' ? -1 : 1) * (e.shiftKey ? 10 : 1), -300, 300);
          sfx('uiMove'); paint();
          return true;
        }
        return false;
      },
      onButton: function (v) {
        if (v !== 'save') return;
        PB.Storage.updateSong(song.id, { offsetMs: val }).then(function () {
          toast('곡별 오프셋을 ' + (val > 0 ? '+' : '') + val + 'ms로 저장했어요', 'ok');
          return refreshLibrary(song.id);
        }).catch(function (err) { toast('저장하지 못했어요: ' + err.message, 'err'); });
      }
    });
  }

  function deleteSongFlow(song) {
    confirmDialog('곡 삭제', '<strong>' + esc(song.title) + '</strong> 을(를) 삭제할까요?<br>음원, 채보, 기록이 모두 사라지며 되돌릴 수 없습니다.', '삭제', true).then(function (ok) {
      if (!ok) return;
      stopPreview();
      cacheDrop(song.id);
      PB.Storage.deleteSong(song.id).then(function () {
        toast('‘' + song.title + '’ 을(를) 삭제했어요');
        return refreshLibrary();
      }).then(function () {
        if (state.screen === 'select') schedulePreview(200);
      }).catch(function (err) { toast('삭제하지 못했어요: ' + err.message, 'err'); });
    });
  }

  function emptyBest() { var best = {}; DIFFS.forEach(function (d) { best[d] = null; }); return best; }

  /**
   * opts.bpmOverride: Number (forced tempo) | null (auto-detect); omitted → keep the song's stored override.
   * opts.confirmed: skip the confirmation dialog (the caller already showed the warning).
   * The override is persisted only when regeneration succeeds.
   */
  function regenerateChart(song, opts) {
    opts = opts || {};
    var hasOpt = Object.prototype.hasOwnProperty.call(opts, 'bpmOverride');
    var bpm = hasOpt ? opts.bpmOverride : song.bpmOverride;
    if (!C.isValidBpm(bpm)) bpm = null;
    var ask = opts.confirmed ? Promise.resolve(true)
      : confirmDialog('채보 재생성', '<strong>' + esc(song.title) + '</strong> 의 채보를 음원에서 다시 만듭니다.' +
        (bpm != null ? '<br>수동 지정한 BPM <strong>' + esc(C.formatBpm(bpm)) + '</strong> 을(를) 사용합니다.' : '') +
        '<br>모든 난이도의 기록이 초기화됩니다.', '재생성');
    ask.then(function (ok) {
      if (!ok) return;
      var jm = openJobsModal('채보 재생성');
      var job = jm.addJob(song.title);
      job.set(0.02, '음원 불러오는 중');
      loadBuffer(song.id).then(function (buf) {
        return runChartGen(buf, job, bpm);
      }).then(function (analysis) {
        job.set(0.96, '저장 중');
        return PB.Storage.updateSong(song.id, { analysis: analysis, best: emptyBest(), bpmOverride: bpm });
      }).then(function () {
        job.done('완료');
        jm.finish();
        toast(bpm != null ? '채보를 다시 만들었어요 · BPM ' + C.formatBpm(bpm) : '채보를 다시 만들었어요', 'ok');
        return refreshLibrary(song.id);
      }).catch(function (err) {
        console.error(err);
        job.fail('실패', '채보를 만들지 못했어요: ' + (err && err.message || err));
        jm.finish();
      });
    });
  }

  // ---------- BPM adjust ----------
  function openBpmModal(song) {
    var cur = typeof song.bpm === 'number' && isFinite(song.bpm) && song.bpm > 0 ? song.bpm : 0;
    var manual = C.isValidBpm(song.bpmOverride);
    var half = cur ? Math.round(cur / 2 * 100) / 100 : 0, dbl = cur ? Math.round(cur * 2 * 100) / 100 : 0;
    var body = h('div', 'bpm-adjust',
      '<div class="bpm-now"><span class="bpm-now-label">현재 BPM</span><span class="offset-big" id="bpm-cur"></span>' +
      '<span class="chip' + (manual ? ' warn' : '') + '">' + (manual ? '수동 지정' +
        (song.bpmAuto ? ' · 자동 감지 값 <b>' + esc(C.formatBpm(song.bpmAuto)) + '</b>' : '') : '자동 감지') + '</span></div>' +
      '<div class="bpm-opts">' +
      '<button class="btn" data-nav data-pick="half"' + (C.isValidBpm(half) ? '' : ' disabled') + '>÷2<span class="bpm-opt-val">' + (half ? esc(C.formatBpm(half)) : '-') + '</span></button>' +
      '<button class="btn" data-nav data-pick="double"' + (C.isValidBpm(dbl) ? '' : ' disabled') + '>×2<span class="bpm-opt-val">' + (dbl ? esc(C.formatBpm(dbl)) : '-') + '</span></button>' +
      '<button class="btn" data-nav data-pick="auto">자동 감지<span class="bpm-opt-val">' + (manual ? '수동 지정 해제' : '다시 감지') + '</span></button>' +
      '</div>' +
      '<div class="field"><label for="bpm-input">직접 입력 (' + C.BPM_MIN + '–' + C.BPM_MAX + ', 소수점 가능)</label>' +
      '<input type="text" id="bpm-input" data-nav inputmode="decimal" maxlength="8" spellcheck="false" autocomplete="off" placeholder="예: 174"></div>' +
      '<div class="bpm-target" id="bpm-target"></div>' +
      '<p class="modal-note">재생성하면 이 곡의 모든 난이도 기록이 초기화됩니다.</p>');
    body.querySelector('#bpm-cur').innerHTML = esc(C.formatBpm(cur)) + '<small>BPM</small>';
    var input = body.querySelector('#bpm-input');
    var target; // undefined = nothing chosen, null = auto, Number = forced
    var inputBad = false;
    function paint() {
      $all('[data-pick]', body).forEach(function (b) {
        var v = b.dataset.pick === 'half' ? half : b.dataset.pick === 'double' ? dbl : null;
        b.classList.toggle('picked', !input.value.trim() && target !== undefined && target === v);
      });
      var t = body.querySelector('#bpm-target');
      t.classList.toggle('bad', inputBad);
      if (inputBad) t.textContent = C.BPM_MIN + '~' + C.BPM_MAX + ' 사이의 숫자를 입력해 주세요';
      else if (target === undefined) t.innerHTML = '바꿀 BPM을 고르세요';
      else if (target === null) t.innerHTML = '새 BPM <b>자동 감지</b>';
      else t.innerHTML = '새 BPM <b>' + esc(C.formatBpm(target)) + '</b>';
      var ok = m && m.panel.querySelector('#bpm-ok');
      if (ok) ok.disabled = inputBad || target === undefined;
    }
    body.addEventListener('click', function (e) {
      var b = e.target.closest('[data-pick]');
      if (!b || b.disabled) return;
      sfx('uiMove');
      input.value = '';
      inputBad = false;
      target = b.dataset.pick === 'half' ? half : b.dataset.pick === 'double' ? dbl : null;
      paint();
    });
    input.addEventListener('input', function () {
      var raw = input.value.trim().replace(',', '.');
      if (!raw) { inputBad = false; target = undefined; paint(); return; }
      var v = /^\d{1,3}(\.\d{0,3})?$/.test(raw) ? parseFloat(raw) : NaN;
      inputBad = !C.isValidBpm(v);
      target = inputBad ? undefined : Math.round(v * 1000) / 1000;
      paint();
    });
    function submit() {
      if (inputBad || target === undefined) { sfx('uiBack'); return; }
      sfx('uiSelect');
      var v = target;
      m.close('ok');
      setTimeout(function () { regenerateChart(song, { bpmOverride: v, confirmed: true }); }, 60);
    }
    var m = openModal({
      title: 'BPM 조정', sub: song.title, body: body,
      focus: '.bpm-opts [data-nav]:not([disabled])',
      buttons: [{ label: '취소', value: null }, { label: '재생성', value: 'ok', primary: true, id: 'bpm-ok', disabled: true }],
      onButton: function (v) { if (v === 'ok') { submit(); return false; } },
      onKey: function (e) { return navKey(e, m.panel, { wrap: true, onSubmit: submit }); }
    });
    paint();
  }

  // ---------- chart export / import ----------
  function exportChart(song) {
    Promise.all([PB.Storage.getMeta(song.id), PB.Storage.getAnalysis(song.id)]).then(function (r) {
      var meta = r[0], an = r[1];
      if (!meta || !an || !an.charts) throw new Error('채보 데이터를 찾을 수 없어요');
      var data = C.makeChartExport(meta, an);
      var name = C.chartFileName(meta.title, meta.artist);
      var url = URL.createObjectURL(new Blob([JSON.stringify(data)], { type: 'application/json' }));
      var a = document.createElement('a');
      a.href = url; a.download = name; a.style.display = 'none';
      document.body.appendChild(a);
      a.click();
      setTimeout(function () { if (a.parentNode) a.parentNode.removeChild(a); URL.revokeObjectURL(url); }, 2000);
      toast('‘' + name + '’ 파일로 내보냈어요', 'ok');
    }).catch(function (err) {
      console.error(err);
      toast('채보를 내보내지 못했어요: ' + (err && err.message || err), 'err', 4000);
    });
  }

  var importTarget = null;
  function pickChartFile(song) {
    importTarget = song.id;
    var input = $('#chart-input');
    input.value = '';
    input.click();
  }

  function importFail(msg) { toast('채보를 가져오지 못했어요 · ' + msg, 'err', 5000); }

  function importChartFile(file) {
    var id = importTarget || (currentSong() && currentSong().id);
    importTarget = null;
    if (!file || !id) return;
    if (file.size > C.CHART_MAX_BYTES) { importFail('파일이 너무 커요 (5MB 이하만 가져올 수 있어요)'); return; }
    var meta;
    Promise.all([PB.Storage.getMeta(id), file.text()]).then(function (r) {
      meta = r[0];
      if (!meta) { importFail('곡을 찾을 수 없어요'); return; }
      var res = C.parseChartFile(r[1], meta.duration);
      if (!res.ok) { importFail(res.error); return; }
      var diff = Math.abs(res.fileDuration - (meta.duration || 0));
      var mismatch = diff > 1 ? '<p class="modal-warn">파일의 곡 길이(<strong>' + C.formatTime(res.fileDuration) + '</strong>)가 이 곡(<strong>' +
        C.formatTime(meta.duration) + '</strong>)과 ' + (Math.round(diff * 10) / 10) + '초 달라요. 다른 음원용 채보일 수 있어요.</p>' : '';
      return confirmDialog('채보 가져오기', mismatch + '<strong>' + esc(meta.title) + '</strong> 의 채보를 파일의 채보로 바꿉니다.<br>모든 난이도의 기록이 초기화됩니다.' +
        (mismatch ? '<br>그래도 가져올까요?' : ''), '가져오기', false, !!mismatch).then(function (ok) {
        if (!ok) return;
        return PB.Storage.updateSong(id, { analysis: res.analysis, best: emptyBest() }).then(function () {
          toast('채보를 가져왔어요', 'ok');
          return refreshLibrary(id);
        });
      });
    }).catch(function (err) {
      console.error(err);
      importFail(err && err.message || String(err));
    });
  }

  // =====================================================================
  //  add songs (picker / drag & drop) → decode → ChartGen → save
  // =====================================================================
  function pickFiles() {
    unlockAudio();
    var input = $('#file-input');
    input.value = '';
    input.click();
  }

  function openJobsModal(title) {
    var list = h('div', 'jobs');
    var m = openModal({
      title: title, body: list, wide: true, closable: false,
      buttons: [{ label: '처리 중…', value: 'close', primary: true, disabled: true, id: 'jobs-close' }],
      onKey: function (e) { if (e.key === 'Escape') { e.preventDefault(); if (m.closable) m.close('close'); return true; } return false; }
    });
    var sub = h('span', 'modal-sub');
    m.panel.querySelector('.modal-head').appendChild(sub);
    function summary() {
      var all = list.children.length, ok = list.querySelectorAll('.job.done').length, bad = list.querySelectorAll('.job.error').length;
      var busy = all - ok - bad;
      sub.textContent = (busy ? (ok + bad) + ' / ' + all + ' 처리됨' : '완료 ' + ok + (bad ? ' · 실패 ' + bad : ''));
    }
    var api = {
      modal: m,
      list: list,
      addJob: function (name) {
        var el = h('div', 'job', '<div class="job-name"></div><div class="job-status">대기 중</div><div class="job-bar"><div class="job-fill"></div></div><div class="job-stage">&nbsp;</div>');
        el.querySelector('.job-name').textContent = name;
        list.appendChild(el);
        el.scrollIntoView && el.scrollIntoView({ block: 'nearest' });
        api.setBusy(true);
        summary();
        return {
          el: el,
          set: function (p, stage, status) {
            el.querySelector('.job-fill').style.width = Math.round(C.clamp(p, 0, 1) * 100) + '%';
            if (stage != null) el.querySelector('.job-stage').textContent = stage;
            el.querySelector('.job-status').textContent = status || Math.round(C.clamp(p, 0, 1) * 100) + '%';
          },
          done: function (msg) {
            el.classList.add('done');
            el.querySelector('.job-fill').style.width = '100%';
            el.querySelector('.job-status').textContent = msg || '완료';
            summary();
          },
          fail: function (status, stage) {
            el.classList.add('error');
            el.querySelector('.job-fill').style.width = '100%';
            el.querySelector('.job-status').textContent = status || '실패';
            el.querySelector('.job-stage').textContent = stage || '';
            summary();
          }
        };
      },
      setBusy: function (busy) {
        var b = m.panel.querySelector('#jobs-close');
        m.closable = !busy;
        if (b) { b.disabled = busy; b.textContent = busy ? '처리 중…' : '확인'; if (!busy) b.focus(); }
      },
      finish: function () { api.setBusy(false); }
    };
    return api;
  }

  /** bpm: Number (40..300) forces the tempo; anything else → auto-detect (option omitted). */
  function runChartGen(buf, job, bpm) {
    var G = window.PB && PB.ChartGen;
    if (!G || typeof G.generate !== 'function') return Promise.reject(new Error('채보 생성 모듈을 찾을 수 없습니다'));
    job.set(0.08, '분석 준비 중');
    var gopts = {
      onProgress: function (p, label) {
        job.set(0.08 + C.clamp(+p || 0, 0, 1) * 0.86, label || '분석 중');
      }
    };
    if (C.isValidBpm(bpm)) gopts.bpm = bpm;
    return Promise.resolve(G.generate(buf, gopts)).then(function (an) {
      if (!an || !an.charts) throw new Error('분석 결과가 올바르지 않습니다');
      return an;
    });
  }

  var addQueue = [];
  var addRunning = false;
  var addSession = null; // {jm, added:[], failed:0}

  function addFiles(fileList) {
    var files = Array.prototype.slice.call(fileList || []).filter(function (f) { return f && typeof f.size === 'number'; });
    if (!files.length) return;
    if (state.screen === 'play') { toast('플레이 중에는 곡을 추가할 수 없어요', 'err'); return; }
    unlockAudio();
    if (!addSession || addSession.jm.modal.closed) {
      if (modalStack.some(function (m) { return !m.closable; })) { toast('다른 작업이 끝난 뒤에 다시 시도해 주세요', 'err'); return; }
      // close any other menu modal first
      while (modalStack.length) modalStack[modalStack.length - 1].close(null);
      addSession = { jm: openJobsModal('곡 추가'), added: [], failed: 0 };
      addSession.jm.modal.done.then(function () { onAddSessionClosed(addSession); });
    }
    files.forEach(function (f) { addQueue.push({ file: f, job: addSession.jm.addJob(f.name), session: addSession }); });
    if (!addRunning) processQueue();
  }

  function processQueue() {
    var item = addQueue.shift();
    if (!item) {
      addRunning = false;
      if (addSession) {
        addSession.jm.finish();
        var s = addSession;
        if (s.added.length) refreshLibrary(s.added[0]);
      }
      return;
    }
    addRunning = true;
    processFile(item).then(processQueue, processQueue);
  }

  function processFile(item) {
    var f = item.file, job = item.job, session = item.session;
    var guess = C.parseFileName(f.name);
    var decoded = null;
    job.set(0.02, '파일 읽는 중');
    return f.arrayBuffer().then(function (ab) {
      job.set(0.05, '오디오 디코딩 중');
      return decodeArrayBuffer(ab).catch(function (err) {
        var e = new Error('지원하지 않는 형식이거나 손상된 파일이에요');
        e.decode = true; e.cause = err;
        throw e;
      });
    }).then(function (buf) {
      if (!buf || !buf.duration || buf.duration < 3) {
        var e = new Error('음원이 너무 짧아요 (3초 이상 필요)'); e.decode = true; throw e;
      }
      decoded = buf;
      return runChartGen(buf, job);
    }).then(function (analysis) {
      job.set(0.96, '라이브러리에 저장 중');
      return PB.Storage.addSong({ title: guess.title, artist: guess.artist, audioBlob: f, analysis: analysis });
    }).then(function (id) {
      cachePut(id, decoded);
      session.added.push(id);
      job.done('완료');
      job.el.querySelector('.job-stage').textContent = (guess.artist ? guess.artist + ' — ' : '') + guess.title;
    }).catch(function (err) {
      console.warn('[UI] 곡 추가 실패:', f.name, err);
      session.failed++;
      job.fail(err && err.decode ? '디코드 실패' : '실패', (err && err.message) || String(err));
    });
  }

  function onAddSessionClosed(s) {
    if (addSession === s) addSession = null;
    var n = s.added.length;
    if (n) {
      toast(n + '곡을 추가했어요' + (s.failed ? ' · ' + s.failed + '개 실패' : ''), 'ok');
      refreshLibrary(s.added[0]).then(function () {
        if (state.screen !== 'select') show('select');
        else select(state.sel, { force: true, silent: true });
      });
    } else if (s.failed) {
      toast('추가된 곡이 없어요', 'err');
    }
  }

  // drag & drop anywhere
  var dragDepth = 0;
  function hasFiles(e) {
    var t = e.dataTransfer && e.dataTransfer.types;
    if (!t) return false;
    for (var i = 0; i < t.length; i++) if (t[i] === 'Files') return true;
    return false;
  }
  function wireDragDrop() {
    var zone = $('#drop-zone');
    window.addEventListener('dragenter', function (e) {
      if (!hasFiles(e)) return;
      e.preventDefault();
      dragDepth++;
      if (state.screen !== 'play') zone.classList.add('show');
    });
    window.addEventListener('dragover', function (e) {
      if (!hasFiles(e)) return;
      e.preventDefault();
      e.dataTransfer.dropEffect = state.screen === 'play' ? 'none' : 'copy';
    });
    window.addEventListener('dragleave', function (e) {
      if (!hasFiles(e)) return;
      dragDepth = Math.max(0, dragDepth - 1);
      if (!dragDepth) zone.classList.remove('show');
    });
    window.addEventListener('drop', function (e) {
      if (!hasFiles(e)) return;
      e.preventDefault();
      dragDepth = 0;
      zone.classList.remove('show');
      if (state.screen === 'play') return;
      addFiles(e.dataTransfer.files);
    });
  }

  // =====================================================================
  //  play
  // =====================================================================
  function startSelected() {
    var song = currentSong();
    if (!song) return;
    if (!song.levels || song.levels[state.diff] == null) { toast('이 난이도의 채보가 없어요', 'err'); return; }
    startGame(song.id, state.diff);
  }

  function startGame(songId, diff) {
    if (!window.PB || !PB.Game || typeof PB.Game.create !== 'function') { toast('게임 엔진을 불러오지 못했어요', 'err'); return; }
    unlockAudio();
    stopPreview();
    sfx('start');
    var token = ++gameToken;
    destroyGame();
    state.play = { songId: songId, diff: diff, token: token, paused: false, game: null };
    $('#play-loading').classList.add('show');
    $('#play-loading-text').textContent = '불러오는 중…';
    $('#play-stage').innerHTML = '';
    show('play');
    Promise.all([PB.Storage.getMeta(songId), PB.Storage.getAnalysis(songId), loadBuffer(songId)]).then(function (r) {
      if (token !== gameToken || state.screen !== 'play') return;
      var meta = r[0], an = r[1], buf = r[2];
      if (!meta || !an || !an.charts || !an.charts[diff]) throw new Error('채보 데이터를 찾을 수 없어요');
      state.play.meta = meta;
      state.play.analysis = an;
      state.play.buffer = buf;
      // the screen transition finishes before the canvas is measured
      setTimeout(function () { if (token === gameToken && state.screen === 'play') createGame(); }, 120);
    }).catch(function (err) {
      console.error(err);
      if (token !== gameToken) return;
      toast('곡을 시작할 수 없어요: ' + (err && err.message || err), 'err', 4000);
      state.play = null;
      show('select', 'back');
    });
  }

  function createGame() {
    var p = state.play;
    if (!p) return;
    destroyGame();
    var token = ++gameToken;
    p.token = token;
    p.paused = false;
    closePause(true);
    var stage = $('#play-stage');
    stage.innerHTML = '';
    var canvas = document.createElement('canvas');
    canvas.id = 'game-canvas';
    stage.appendChild(canvas);
    var s = C.snapshot();
    s.audioOffsetMs = (C.settings.audioOffsetMs || 0) + (p.meta.offsetMs || 0);
    var chart = p.analysis.charts[p.diff];
    p.autoplay = !!s.autoplay;
    try {
      p.game = PB.Game.create({
        canvas: canvas,
        audioBuffer: p.buffer,
        chart: chart,
        meta: { title: p.meta.title, artist: p.meta.artist, bpm: p.analysis.bpm || p.meta.bpm, offset: p.analysis.offset || 0, difficulty: p.diff, level: chart.level },
        settings: s,
        onFinish: function (result) { if (token === gameToken) onGameFinish(result); },
        onPauseChange: function (paused) { if (token === gameToken) onPauseChange(paused); }
      });
      $('#play-loading').classList.remove('show');
      if (document.activeElement && document.activeElement !== document.body) document.activeElement.blur();
      p.game.start();
    } catch (err) {
      console.error(err);
      toast('게임을 시작하지 못했어요: ' + (err && err.message || err), 'err', 4000);
      destroyGame();
      state.play = null;
      show('select', 'back');
    }
  }

  function destroyGame() {
    var p = state.play;
    if (p && p.game) {
      var g = p.game;
      p.game = null;
      try { g.destroy(); } catch (e) { console.warn(e); }
    }
  }

  function onPauseChange(paused) {
    if (!state.play) return;
    state.play.paused = !!paused;
    if (paused) openPause(); else closePause();
  }

  function openPause() {
    var pm = $('#pause-menu');
    var p = state.play;
    if (!p || pm.classList.contains('open')) return;
    $('#pause-song').textContent = (p.meta ? p.meta.title : '') + ' · ' + DIFF_LABEL[p.diff];
    pm.classList.add('open');
    pm.setAttribute('aria-hidden', 'false');
    sfx('uiBack');
    setTimeout(function () { var b = pm.querySelector('[data-act="resume"]'); if (b && pm.classList.contains('open')) b.focus({ preventScroll: true }); }, 20);
  }

  function closePause(silent) {
    var pm = $('#pause-menu');
    if (!pm || !pm.classList.contains('open')) return;
    pm.classList.remove('open');
    pm.setAttribute('aria-hidden', 'true');
    if (document.activeElement && pm.contains(document.activeElement)) document.activeElement.blur();
  }

  function pauseAction(act) {
    var p = state.play;
    if (!p) return;
    if (act === 'resume') {
      sfx('uiSelect');
      closePause();
      p.paused = false;
      if (p.game) { try { p.game.resume(); } catch (e) { console.warn(e); } }
    } else if (act === 'restart') {
      sfx('uiSelect');
      closePause();
      createGame();
    } else if (act === 'quit') {
      sfx('uiBack');
      closePause();
      gameToken++;
      destroyGame();
      state.play = null;
      show('select', 'back');
    }
  }

  function autoPause() {
    var p = state.play;
    if (state.screen !== 'play' || !p || !p.game || p.paused) return;
    try { p.game.pause(); } catch (e) { return; }
    p.paused = true;
    openPause();
  }

  function playKey(e) {
    var pm = $('#pause-menu');
    if (!pm.classList.contains('open')) return; // gameplay keys belong to the engine
    if (e.key === 'Escape') return; // engine toggles pause on Esc and reports via onPauseChange
    navKey(e, pm, { wrap: true, onEnter: function () { pauseAction('resume'); } });
  }

  // =====================================================================
  //  result
  // =====================================================================
  function onGameFinish(result) {
    var p = state.play;
    if (!p) return;
    result = result || {};
    var finished = { songId: p.songId, diff: p.diff, meta: p.meta, analysis: p.analysis, result: result, autoplay: p.autoplay };
    state.lastPlay = { songId: p.songId, diff: p.diff };
    var save = p.autoplay ? Promise.resolve({ newBest: false, previous: p.meta.best ? p.meta.best[p.diff] : null, skipped: true })
      : PB.Storage.saveScore(p.songId, p.diff, result).catch(function (err) { console.error(err); return { newBest: false, previous: null }; });
    save.then(function (rec) {
      finished.record = rec;
      var token = gameToken;
      showResult(finished);
      setTimeout(function () { if (token === gameToken) { destroyGame(); state.play = null; } }, 320);
      refreshLibrary(p.songId);
    });
  }

  function showResult(f) {
    var r = f.result, meta = f.meta;
    var counts = r.counts || {};
    var total = r.totalNotes || ((counts.perfect || 0) + (counts.great || 0) + (counts.good || 0) + (counts.miss || 0)) || 1;
    var rank = RANK_ORDER.indexOf(r.rank) >= 0 ? r.rank : 'D';
    var level = f.analysis && f.analysis.charts && f.analysis.charts[f.diff] ? f.analysis.charts[f.diff].level : '-';
    $('#result-sub').textContent = DIFF_LABEL[f.diff] + ' · Lv.' + level;
    $('#result-title').textContent = meta.title;
    $('#result-artist').textContent = artistText(meta.artist);
    $('#result-chips').innerHTML = '<span class="chip" style="border-color:' + diffColorVar(f.diff) + ';color:' + diffColorVar(f.diff) + '"><b style="color:inherit">' + DIFF_LABEL[f.diff] + ' ' + level + '</b></span>' +
      '<span class="chip">BPM <b>' + Math.round(meta.bpm || (f.analysis && f.analysis.bpm) || 0) + '</b></span>';
    drawJacket($('#result-jacket'), meta);

    var stage = $('#rank-stage');
    stage.classList.remove('show');
    var letter = $('#rank-letter');
    letter.className = 'rank-letter rk-' + rank;
    letter.textContent = rank;
    $('#result-score').textContent = C.formatScore(0);
    $('#result-badges').innerHTML = '';

    var bars = $('#judge-bars');
    bars.innerHTML = '';
    JUDGES.forEach(function (j) {
      var c = counts[j.key] || 0;
      var row = h('div', 'jb-row', '<span class="jb-name" style="color:' + j.color + '">' + j.label + '</span>' +
        '<div class="jb-track"><div class="jb-fill" style="background:' + j.color + ';color:' + j.color + '"></div></div>' +
        '<span class="jb-count">' + C.formatInt(c) + '</span>');
      row.querySelector('.jb-fill').dataset.w = Math.min(100, (c / total) * 100).toFixed(2);
      bars.appendChild(row);
    });
    var acc = typeof r.accuracy === 'number' ? r.accuracy : 0;
    $('#stat-grid').innerHTML =
      '<div class="stat"><div class="stat-label">최대 콤보</div><div class="stat-value">' + C.formatInt(r.maxCombo) + '<small>/ ' + C.formatInt(r.totalNotes || total) + '</small></div></div>' +
      '<div class="stat"><div class="stat-label">정확도</div><div class="stat-value">' + acc.toFixed(2) + '<small>%</small></div></div>' +
      '<div class="stat"><div class="stat-label">EARLY 빠름</div><div class="stat-value" style="color:var(--cyan)">' + C.formatInt(r.early) + '</div></div>' +
      '<div class="stat"><div class="stat-label">LATE 느림</div><div class="stat-value" style="color:var(--magenta)">' + C.formatInt(r.late) + '</div></div>';

    show('result');
    sfx('result');
    var token = ++resultToken;
    // bars grow
    setTimeout(function () {
      $all('#judge-bars .jb-fill').forEach(function (el, i) {
        setTimeout(function () { el.style.width = el.dataset.w + '%'; }, i * 90);
      });
    }, 200);
    // score count-up
    var target = Math.round(r.score || 0), t0 = performance.now() + 250, dur = 1150;
    (function tick(now) {
      if (token !== resultToken) return;
      var k = C.clamp((now - t0) / dur, 0, 1);
      var e = 1 - Math.pow(1 - k, 3);
      $('#result-score').textContent = C.formatScore(target * e);
      if (k < 1) requestAnimationFrame(tick);
    })(performance.now());
    // rank reveal
    setTimeout(function () {
      if (token !== resultToken) return;
      stage.classList.add('show');
      sfx(RANK_ORDER.indexOf(rank) >= RANK_ORDER.indexOf('A') ? 'rankUp' : 'uiSelect');
    }, 1450);
    // badges
    setTimeout(function () {
      if (token !== resultToken) return;
      var bh = '';
      var delay = 0;
      function badge(cls, text) { bh += '<span class="badge ' + cls + '" style="animation-delay:' + delay + 'ms">' + text + '</span>'; delay += 140; }
      if (r.allPerfect) badge('ap', 'ALL PERFECT');
      else if (r.fullCombo) badge('fc', 'FULL COMBO');
      var rec = f.record || {};
      if (f.autoplay) badge('auto', 'AUTO PLAY · 기록 미저장');
      else if (rec.newBest) badge('newrec', rec.previous ? 'NEW RECORD +' + C.formatInt(target - rec.previous.score) : 'NEW RECORD');
      $('#result-badges').innerHTML = bh + '<div class="prev-best" style="flex-basis:100%;text-align:center">' +
        (f.autoplay ? '' : rec.previous ? '이전 최고 ' + C.formatScore(rec.previous.score) + ' (' + esc(rec.previous.rank) + ')' : '첫 플레이 기록') + '</div>';
    }, 2000);
    setTimeout(function () {
      var b = $('#screen-result [data-act="back"]');
      if (b && state.screen === 'result') b.focus({ preventScroll: true });
    }, 300);
  }
  var resultToken = 0;

  function resultAction(act) {
    if (act === 'retry' && state.lastPlay) { sfx('uiSelect'); startGame(state.lastPlay.songId, state.lastPlay.diff); }
    else if (act === 'back') { sfx('uiBack'); resultToken++; show('select', 'back'); }
  }
  function resultKey(e) {
    if (e.code === 'KeyR' && !e.repeat) { resultAction('retry'); return; }
    if (e.key === 'Escape' || e.key === 'Backspace') { e.preventDefault(); resultAction('back'); return; }
    navKey(e, screens.result, { onEnter: function () { resultAction('back'); } });
  }

  // =====================================================================
  //  settings
  // =====================================================================
  var SETTING_ROWS = {
    noteSpeed: { type: 'slider', label: '노트 속도', desc: '높을수록 노트가 빠르게 내려옵니다', min: 1, max: 12, step: 0.5, fine: 0.5,
      fmt: function (v) { return v.toFixed(1) + '<small> · ' + C.approachTime(v).toFixed(2) + '초</small>'; } },
    audioOffsetMs: { type: 'slider', label: '오디오 오프셋', desc: '양수 = 노트 판정을 늦게 (소리가 늦게 들릴 때)', min: -300, max: 300, step: 5, fine: 1, zero: true,
      fmt: function (v) { return (v > 0 ? '+' : '') + v + '<small> ms</small>'; } },
    musicVolume: { type: 'slider', label: '음악 음량', min: 0, max: 1, step: 0.05, fine: 0.01, fmt: pct },
    sfxVolume: { type: 'slider', label: '효과음 음량', min: 0, max: 1, step: 0.05, fine: 0.01, fmt: pct },
    hitSound: { type: 'toggle', label: '타격음', desc: '노트를 칠 때 효과음 재생' },
    easyFlick: { type: 'toggle', label: '간편 플릭', desc: '탭 키로도 플릭 노트를 처리' },
    autoplay: { type: 'toggle', label: '오토플레이', desc: '자동 연주 감상 (기록 저장 안 됨)' },
    bgDim: { type: 'slider', label: '배경 어둡기', desc: '플레이 화면 배경의 밝기', min: 0, max: 1, step: 0.05, fine: 0.01, fmt: pct }
  };
  function pct(v) { return Math.round(v * 100) + '<small>%</small>'; }

  function openSettings(from) {
    state.settingsReturn = from || 'title';
    show('settings');
  }

  function renderSettings() {
    var body = $('#settings-body');
    body.innerHTML = '';
    var left = h('div', 'set-col'), right = h('div', 'set-col');
    left.appendChild(makeGroup('게임플레이', ['noteSpeed', 'easyFlick', 'autoplay']));
    var audioGroup = makeGroup('오디오', ['audioOffsetMs', 'musicVolume', 'sfxVolume', 'hitSound']);
    var offRow = audioGroup.querySelector('.set-row[data-key="audioOffsetMs"]');
    audioGroup.insertBefore(makeCalibRow(), offRow.nextSibling);
    left.appendChild(audioGroup);
    right.appendChild(makeGroup('화면', ['bgDim']));
    right.appendChild(makeKeyGroup());
    right.appendChild(h('div', 'set-group glass set-help',
      '<h3>오프셋 맞추기</h3><ul>' +
      '<li>노트가 판정선에 닿을 때 <b>소리가 늦게</b> 들리면 오디오 오프셋을 <b>+</b> 쪽으로 올리세요.</li>' +
      '<li>판정이 계속 <b class="c-late">LATE</b>로 나오면 <b>+</b>, <b class="c-early">EARLY</b>로 나오면 <b>−</b> 쪽으로 5~10ms씩 조정해 보세요.</li>' +
      '<li><b>오프셋 측정</b>을 열고 일정한 박자 소리에 맞춰 키를 누르면 추천 값을 계산해 줘요. 이어폰을 바꿨을 때 한 번씩 측정해 보세요.</li>' +
      '<li>블루투스 이어폰은 지연이 커서 +100ms 이상이 필요할 수 있어요. 특정 곡만 어긋나면 곡 메뉴의 ‘곡별 오프셋’을 쓰세요.</li></ul>'));
    body.appendChild(left); body.appendChild(right);
  }

  function makeGroup(title, keys) {
    var g = h('div', 'set-group glass', '<h3>' + esc(title) + '</h3>');
    keys.forEach(function (k) { g.appendChild(makeRow(k)); });
    return g;
  }

  var sfxThrottle = 0;
  function adjustSfx(key) {
    var now = performance.now();
    if (now - sfxThrottle < 60) return;
    sfxThrottle = now;
    sfx(key === 'sfxVolume' ? 'tap' : 'uiMove');
  }

  function makeRow(key) {
    var def = SETTING_ROWS[key];
    var row = h('div', 'set-row');
    row.tabIndex = 0;
    row.setAttribute('data-nav', '');
    row.dataset.key = key;
    var labelHtml = '<div class="set-label">' + esc(def.label) + (def.desc ? '<small>' + esc(def.desc) + '</small>' : '') + '</div>';
    if (def.type === 'slider') {
      row.innerHTML = labelHtml + '<div class="slider"><div class="slider-track"><div class="slider-fill"></div>' + (def.zero ? '<div class="slider-zero"></div>' : '') +
        '</div><div class="slider-thumb"></div></div><div class="set-value"></div>';
      var slider = row.querySelector('.slider');
      var paint = function () {
        var v = C.settings[key];
        var f = (v - def.min) / (def.max - def.min);
        row.querySelector('.slider-thumb').style.left = (f * 100) + '%';
        var fill = row.querySelector('.slider-fill');
        if (def.zero) {
          var z = (0 - def.min) / (def.max - def.min);
          fill.style.left = (Math.min(f, z) * 100) + '%';
          fill.style.width = (Math.abs(f - z) * 100) + '%';
          row.querySelector('.slider-zero').style.left = (z * 100) + '%';
        } else { fill.style.left = '0'; fill.style.width = (f * 100) + '%'; }
        row.querySelector('.set-value').innerHTML = def.fmt(v);
      };
      var setV = function (v) {
        v = C.clamp(Math.round(v / def.fine) * def.fine, def.min, def.max);
        v = +v.toFixed(4);
        if (v === C.settings[key]) return false;
        C.settings[key] = v;
        C.saveSettings();
        paint();
        return true;
      };
      row.__adjust = function (dir, fine) {
        if (setV(C.settings[key] + dir * (fine ? def.fine : def.step))) adjustSfx(key);
      };
      row.__paint = paint;
      var dragging = false;
      var fromX = function (e) {
        var r = slider.getBoundingClientRect();
        var f = C.clamp((e.clientX - r.left) / r.width, 0, 1);
        var raw = def.min + f * (def.max - def.min);
        if (setV(Math.round(raw / def.step) * def.step)) adjustSfx(key);
      };
      slider.addEventListener('pointerdown', function (e) {
        dragging = true; slider.setPointerCapture(e.pointerId); row.focus({ preventScroll: true }); fromX(e);
      });
      slider.addEventListener('pointermove', function (e) { if (dragging) fromX(e); });
      slider.addEventListener('pointerup', function () { dragging = false; });
      slider.addEventListener('pointercancel', function () { dragging = false; });
      paint();
    } else {
      row.innerHTML = labelHtml + '<div class="toggle" role="switch"></div><div class="set-value"></div>';
      var paintT = function () {
        var on = !!C.settings[key];
        row.querySelector('.toggle').classList.toggle('on', on);
        row.querySelector('.toggle').setAttribute('aria-checked', on ? 'true' : 'false');
        row.querySelector('.set-value').innerHTML = on ? '켜짐' : '<small>꺼짐</small>';
      };
      var flip = function () {
        C.settings[key] = !C.settings[key];
        C.saveSettings();
        paintT();
        sfx('uiSelect');
      };
      row.__adjust = function () { flip(); };
      row.__activate = flip;
      row.addEventListener('click', function () { row.focus({ preventScroll: true }); flip(); });
      paintT();
    }
    return row;
  }

  function makeCalibRow() {
    var row = h('div', 'set-row set-action');
    row.tabIndex = 0;
    row.setAttribute('data-nav', '');
    row.dataset.key = 'calibrate';
    row.innerHTML = '<div class="set-label">오프셋 측정<small>박자 소리에 맞춰 눌러 추천 값을 찾아요</small></div>' +
      '<span class="set-action-btn">측정하기 ›</span>';
    row.__activate = function () { openCalibration(); };
    row.addEventListener('click', function () { row.focus({ preventScroll: true }); openCalibration(); });
    return row;
  }

  // =====================================================================
  //  offset calibration
  //  Clicks are scheduled on the AudioContext timeline; taps are read with PB.Audio.now() (output-latency
  //  compensated, same clock the game judges with), so the median tap−click deviation is directly the
  //  audioOffsetMs the game needs (positive = the player hears/taps late).
  // =====================================================================
  var CALIB_BPM = 100, CALIB_WARMUP = 4, CALIB_COUNT = 16, CALIB_MAX_CLICKS = 40, CALIB_LEAD = 0.6;
  var calib = null;

  function audioNow() {
    var A = audioApi();
    if (!A || !A.ctx) return 0;
    if (typeof A.now === 'function') return A.now();
    var ctx = A.ctx, ts = ctx.getOutputTimestamp ? ctx.getOutputTimestamp() : null;
    if (ts && ts.performanceTime > 0 && ts.contextTime > 0) {
      var t = ts.contextTime + (performance.now() - ts.performanceTime) / 1000;
      if (t <= ctx.currentTime + 0.05 && t >= ctx.currentTime - 0.5) return t;
    }
    return ctx.currentTime - (ctx.outputLatency || ctx.baseLatency || 0);
  }
  /** event time on the audioNow() clock (same correction as the engine's input module) */
  function eventAudioTime(e) {
    var t = audioNow();
    var ts = e && e.timeStamp;
    if (ts) {
      var d = (performance.now() - ts) / 1000;
      if (d > 0 && d < 0.25) t -= d;
    }
    return t;
  }

  function openCalibration() {
    if (calib) return;
    sfx('uiSelect');
    stopPreview();
    var beat = 60 / CALIB_BPM;
    var body = h('div', 'calib',
      '<p class="calib-lead">일정한 박자로 ‘틱’ 소리가 납니다. 소리에 맞춰 <kbd>Space</kbd>(또는 탭 키)나 아래 원을 누르세요.<br>' +
      '처음 ' + CALIB_WARMUP + '번은 연습이고, 다음 ' + CALIB_COUNT + '번으로 측정합니다.</p>' +
      '<button class="calib-pad" data-nav type="button" aria-label="박자에 맞춰 누르기"><span class="calib-ring"></span>' +
      '<span class="calib-main"></span><span class="calib-sub"></span></button>' +
      '<div class="calib-dots" aria-hidden="true"></div>' +
      '<div class="calib-result" hidden></div>');
    var pad = body.querySelector('.calib-pad'), ring = body.querySelector('.calib-ring');
    var dots = body.querySelector('.calib-dots'), resBox = body.querySelector('.calib-result');
    for (var i = 0; i < CALIB_WARMUP + CALIB_COUNT; i++) dots.appendChild(h('span', 'calib-dot' + (i < CALIB_WARMUP ? ' warm' : '')));

    var st = calib = {
      phase: 'ready', clicks: [], taps: [], next: 0, timer: 0, raf: 0, nodes: [], result: null, modal: null,
      run: 0 // bumps on every (re)start / close so stale async work is ignored
    };

    function setPad(main, sub) {
      body.querySelector('.calib-main').textContent = main;
      body.querySelector('.calib-sub').textContent = sub;
    }
    function paintDots() {
      $all('.calib-dot', dots).forEach(function (d, k) { d.classList.toggle('on', k < st.taps.length); });
    }
    function setButtons() {
      var m = st.modal;
      if (!m) return;
      if (st.phase === 'result') m.setButtons([{ label: '취소', value: null }, { label: '다시 측정', value: 'retry', close: false }, { label: '적용', value: 'apply', primary: true }]);
      else if (st.phase === 'fail') m.setButtons([{ label: '취소', value: null }, { label: '다시 측정', value: 'retry', primary: true, close: false }]);
      else m.setButtons([{ label: '취소', value: null }]);
    }
    function stopAudio() {
      clearInterval(st.timer); st.timer = 0;
      cancelAnimationFrame(st.raf); st.raf = 0;
      st.nodes.forEach(function (n) {
        try { n.osc.onended = null; n.osc.stop(0); } catch (e) { /* not started / already stopped */ }
        try { n.osc.disconnect(); n.gain.disconnect(); } catch (e) { /* ignore */ }
      });
      st.nodes = [];
      ring.style.opacity = '0';
      pad.style.removeProperty('--pulse');
    }
    function scheduleClick(ctx, when, accent) {
      var A = audioApi();
      var osc = ctx.createOscillator(), g = ctx.createGain();
      osc.type = 'sine';
      osc.frequency.value = accent ? 1760 : 1318.5;
      g.gain.setValueAtTime(0, when);
      g.gain.linearRampToValueAtTime(0.5, when + 0.002);
      g.gain.exponentialRampToValueAtTime(0.001, when + 0.07);
      osc.connect(g);
      g.connect((A && A.master) || ctx.destination);
      osc.start(when);
      osc.stop(when + 0.09);
      var node = { osc: osc, gain: g };
      st.nodes.push(node);
      osc.onended = function () {
        try { g.disconnect(); } catch (e) { /* ignore */ }
        var k = st.nodes.indexOf(node); if (k >= 0) st.nodes.splice(k, 1);
      };
    }
    function pump(ctx) {
      var horizon = ctx.currentTime + 0.2;
      while (st.clicks.length < CALIB_MAX_CLICKS && st.next < horizon) {
        scheduleClick(ctx, st.next, st.clicks.length % 4 === 0);
        st.clicks.push(st.next);
        st.next += beat;
      }
      // out of clicks: give the last one time to be answered, then evaluate what we have
      if (st.clicks.length >= CALIB_MAX_CLICKS && audioNow() > st.clicks[st.clicks.length - 1] + beat) finish();
    }
    function frame() {
      if (st.phase !== 'running') return;
      st.raf = requestAnimationFrame(frame);
      var now = audioNow(), last = -1;
      for (var k = st.clicks.length - 1; k >= 0; k--) { if (st.clicks[k] <= now) { last = st.clicks[k]; break; } }
      var p = last < 0 ? 0 : Math.exp(-(now - last) * 7);
      ring.style.opacity = p.toFixed(3);
      ring.style.transform = 'scale(' + (1 + (1 - p) * 0.22).toFixed(3) + ')';
      pad.style.setProperty('--pulse', p.toFixed(3));
    }
    function start() {
      var run = ++st.run;
      stopAudio();
      stopPreview();
      st.phase = 'starting'; st.clicks = []; st.taps = []; st.result = null;
      resBox.hidden = true; pad.hidden = false; dots.hidden = false;
      paintDots(); setButtons();
      setPad('준비 중…', '');
      ensureAudio().then(function () {
        if (run !== st.run || !st.modal || st.modal.closed) return;
        var A = audioApi(), ctx = A && A.ctx;
        if (!ctx || ctx.state !== 'running') { fail('오디오를 시작하지 못했어요. 화면을 한 번 클릭한 뒤 다시 측정해 주세요.'); return; }
        st.phase = 'running';
        st.next = ctx.currentTime + CALIB_LEAD;
        setPad('듣고 누르기', '연습 0 / ' + CALIB_WARMUP);
        st.timer = setInterval(function () { pump(ctx); }, 25);
        pump(ctx);
        st.raf = requestAnimationFrame(frame);
      });
    }
    function tap(e) {
      if (st.phase === 'ready' || st.phase === 'fail') { start(); return; }
      if (st.phase !== 'running' || !st.clicks.length) return;
      var t = eventAudioTime(e);
      if (t < st.clicks[0] - beat / 2) return; // before the first click: not an answer
      st.taps.push(t);
      paintDots();
      pad.classList.remove('hit'); void pad.offsetWidth; pad.classList.add('hit');
      var n = st.taps.length;
      if (n <= CALIB_WARMUP) setPad('듣고 누르기', '연습 ' + n + ' / ' + CALIB_WARMUP);
      else setPad(String(n - CALIB_WARMUP), '측정 ' + (n - CALIB_WARMUP) + ' / ' + CALIB_COUNT);
      if (n >= CALIB_WARMUP + CALIB_COUNT) finish();
    }
    function finish() {
      if (st.phase !== 'running') return;
      stopAudio();
      var r = C.calibrateOffset(st.taps.slice(CALIB_WARMUP), st.clicks, { outlierMs: 200, minValid: 10 });
      if (!r) {
        var got = Math.max(0, st.taps.length - CALIB_WARMUP);
        fail(got < CALIB_COUNT ? '입력이 부족해요 (' + got + ' / ' + CALIB_COUNT + '번). 소리에 맞춰 끝까지 눌러 주세요.'
          : '소리와 많이 어긋난 입력이 많아 값을 계산하지 못했어요. 다시 측정해 주세요.');
        return;
      }
      st.result = r;
      st.phase = 'result';
      var cur = C.settings.audioOffsetMs;
      var sign = function (v) { return (v > 0 ? '+' : '') + v; };
      resBox.innerHTML = '<div class="calib-label">추천 오디오 오프셋</div>' +
        '<div class="offset-big">' + sign(r.suggestedMs) + '<small>ms</small></div>' +
        '<div class="chips"><span class="chip">중앙값 <b>' + sign(r.medianMs) + 'ms</b></span>' +
        '<span class="chip' + (r.spreadMs > 50 ? ' warn' : '') + '">편차 <b>±' + r.spreadMs + 'ms</b></span>' +
        '<span class="chip">유효 입력 <b>' + r.used + ' / ' + (r.used + r.dropped) + '</b></span>' +
        '<span class="chip">현재 설정 <b>' + sign(cur) + 'ms</b></span></div>' +
        '<p class="calib-note">' + (r.spreadMs > 50 ? '입력 간격이 많이 흔들렸어요. 정확한 값을 원하면 다시 측정해 보세요.'
          : '적용하면 오디오 오프셋이 ' + sign(r.suggestedMs) + 'ms로 바뀝니다. 양수일수록 노트 판정이 늦어집니다.') + '</p>';
      pad.hidden = true; dots.hidden = true; resBox.hidden = false;
      setButtons();
      sfx('uiSelect');
    }
    function fail(msg) {
      stopAudio();
      st.phase = 'fail';
      resBox.innerHTML = '<p class="calib-fail"></p>';
      resBox.querySelector('.calib-fail').textContent = msg;
      pad.hidden = true; dots.hidden = true; resBox.hidden = false;
      setButtons();
    }

    pad.addEventListener('pointerdown', function (e) {
      if (e.button !== 0) return;
      e.preventDefault();
      pad.focus({ preventScroll: true });
      tap(e);
    });
    pad.__activate = function () { if (st.phase === 'ready') start(); }; // Enter on the focused pad starts
    setPad('시작', 'Space 또는 클릭');

    st.modal = openModal({
      title: '오프셋 측정', sub: CALIB_BPM + ' BPM', body: body,
      focus: '.calib-pad',
      buttons: [{ label: '취소', value: null }],
      onKey: function (e) {
        var code = e.code, s = C.settings;
        var isTap = code === 'Space' || (s.keysTap || []).indexOf(code) >= 0 || (s.keysFlick || []).indexOf(code) >= 0;
        if (isTap && (st.phase === 'ready' || st.phase === 'starting' || st.phase === 'running')) {
          e.preventDefault();
          if (!e.repeat) tap(e);
          return true;
        }
        return false;
      },
      onButton: function (v) {
        if (v === 'retry') { start(); return false; }
        if (v === 'apply' && st.result) {
          C.settings.audioOffsetMs = C.clamp(st.result.suggestedMs, -300, 300);
          C.saveSettings();
          var row = $('#settings-body .set-row[data-key="audioOffsetMs"]');
          if (row && row.__paint) row.__paint();
          toast('오디오 오프셋을 ' + (C.settings.audioOffsetMs > 0 ? '+' : '') + C.settings.audioOffsetMs + 'ms로 설정했어요', 'ok');
        }
      },
      onClose: function () {
        st.run++;
        stopAudio();
        st.phase = 'closed';
        if (calib === st) calib = null;
      }
    });
  }

  function closeCalibration() {
    if (calib && calib.modal && !calib.modal.closed) calib.modal.close(null);
  }

  function makeKeyGroup() {
    var g = h('div', 'set-group glass', '<h3>키 설정</h3>');
    var map = h('div', 'keymap');
    map.appendChild(h('span', ''));
    for (var i = 0; i < 6; i++) map.appendChild(h('span', 'km-lane', '레인 ' + (i + 1)));
    [['keysFlick', '플릭', 'flick'], ['keysTap', '탭', 'tap']].forEach(function (row) {
      map.appendChild(h('span', 'km-label ' + row[2], row[1]));
      for (var j = 0; j < 6; j++) {
        var b = h('button', 'keycap ' + row[2]);
        b.setAttribute('data-nav', '');
        b.dataset.kind = row[0];
        b.dataset.idx = j;
        b.title = row[1] + ' · 레인 ' + (j + 1) + ' — 클릭 후 새 키를 누르세요';
        b.textContent = C.keyLabel(C.settings[row[0]][j]);
        b.addEventListener('click', onKeycapClick);
        map.appendChild(b);
      }
    });
    g.appendChild(map);
    g.appendChild(h('p', 'keymap-note', '바꿀 칸을 선택하고 새 키를 누르세요. <kbd>Esc</kbd> 취소 · 이미 쓰는 키를 고르면 두 칸의 키를 서로 바꿉니다.<br>플릭 노트(▲)는 플릭 키로 칩니다. ‘간편 플릭’을 켜면 탭 키로도 처리돼요.'));
    var resetRow = h('div', '', '');
    resetRow.style.marginTop = '0.6rem';
    var rb = h('button', 'btn btn-sm', '키 설정만 기본값으로');
    rb.setAttribute('data-nav', '');
    rb.addEventListener('click', function () {
      C.settings.keysTap = C.DEFAULTS.keysTap.slice();
      C.settings.keysFlick = C.DEFAULTS.keysFlick.slice();
      C.saveSettings();
      sfx('uiSelect');
      refreshKeycaps();
      toast('키 설정을 기본값으로 되돌렸어요');
    });
    resetRow.appendChild(rb);
    g.appendChild(resetRow);
    return g;
  }

  function refreshKeycaps() {
    $all('#settings-body .keycap').forEach(function (b) {
      b.textContent = C.keyLabel(C.settings[b.dataset.kind][+b.dataset.idx]);
    });
  }

  function onKeycapClick(e) {
    var b = e.currentTarget;
    if (state.capture && state.capture.el === b) { cancelCapture(); return; }
    cancelCapture();
    sfx('uiSelect');
    state.capture = { el: b, kind: b.dataset.kind, idx: +b.dataset.idx };
    b.classList.add('capturing');
    b.textContent = '…';
    b.focus({ preventScroll: true });
  }

  function cancelCapture() {
    var c = state.capture;
    if (!c) return;
    state.capture = null;
    c.el.classList.remove('capturing');
    c.el.textContent = C.keyLabel(C.settings[c.kind][c.idx]);
  }

  function handleCapture(e) {
    var c = state.capture;
    e.preventDefault();
    e.stopPropagation();
    if (e.repeat) return;
    if (e.key === 'Escape') { sfx('uiBack'); cancelCapture(); return; }
    var code = e.code;
    if (!code || code === 'Unidentified') { toast('이 키는 사용할 수 없어요', 'err'); return; }
    var s = C.settings;
    var old = s[c.kind][c.idx];
    var swapped = null;
    ['keysTap', 'keysFlick'].forEach(function (kind) {
      s[kind].forEach(function (k, i) {
        if (k === code && !(kind === c.kind && i === c.idx)) {
          s[kind][i] = old;
          swapped = { kind: kind, idx: i };
        }
      });
    });
    s[c.kind][c.idx] = code;
    C.saveSettings();
    var el = c.el;
    state.capture = null;
    el.classList.remove('capturing');
    refreshKeycaps();
    el.classList.remove('flash'); void el.offsetWidth; el.classList.add('flash');
    sfx('uiSelect');
    if (swapped) {
      var other = $('#settings-body .keycap[data-kind="' + swapped.kind + '"][data-idx="' + swapped.idx + '"]');
      if (other) { other.classList.remove('flash'); void other.offsetWidth; other.classList.add('flash'); }
      toast(C.keyLabel(code) + ' 키가 이미 ' + (swapped.kind === 'keysTap' ? '탭' : '플릭') + ' 레인 ' + (swapped.idx + 1) + '에 있어서 ' + C.keyLabel(old) + ' 키와 서로 바꿨어요');
    }
  }

  function settingsBack() {
    cancelCapture();
    sfx('uiBack');
    show(state.settingsReturn === 'select' ? 'select' : 'title', 'back');
  }

  function settingsKey(e) {
    if (e.key === 'Escape' || e.key === 'Backspace') { e.preventDefault(); settingsBack(); return; }
    navKey(e, screens.settings);
  }

  function resetAllSettings() {
    confirmDialog('기본값으로 되돌리기', '모든 설정(키 설정 포함)을 기본값으로 되돌릴까요?', '되돌리기', true).then(function (ok) {
      if (!ok) return;
      C.resetSettings();
      renderSettings();
      toast('설정을 기본값으로 되돌렸어요');
      var r = $('#settings-body [data-nav]'); if (r) r.focus({ preventScroll: true });
    });
  }

  // =====================================================================
  //  global keyboard routing
  // =====================================================================
  function onKeyDown(e) {
    unlockAudio();
    if (state.capture && state.screen === 'settings') { handleCapture(e); return; }
    var top = modalStack[modalStack.length - 1];
    if (top) {
      if (top.onKey && top.onKey(e)) return;
      if (e.key === 'Escape') {
        e.preventDefault();
        if (top.closable) { sfx('uiBack'); top.close(null); }
        return;
      }
      if (e.key === 'Tab') { e.preventDefault(); spatialMove(top.panel, e.shiftKey ? 'up' : 'down', true); return; }
      navKey(e, top.panel, { wrap: true });
      return;
    }
    switch (state.screen) {
      case 'title': titleKey(e); break;
      case 'select': selectKey(e); break;
      case 'play': playKey(e); break;
      case 'result': resultKey(e); break;
      case 'settings': settingsKey(e); break;
    }
  }

  // =====================================================================
  //  init
  // =====================================================================
  function init() {
    C = PB.Core;
    ['title', 'select', 'play', 'result', 'settings'].forEach(function (n) { screens[n] = $('#screen-' + n); });
    var ui = C.uiState();
    if (DIFFS.indexOf(ui.diff) >= 0) state.diff = ui.diff;
    if (SORT_LABEL[ui.sort]) state.sort = ui.sort;

    BG.init($('#bg-canvas'));

    // first user gesture → audio
    window.addEventListener('pointerdown', unlockAudio, true);
    document.addEventListener('keydown', onKeyDown);

    C.on('settings', function () { applyVolumes(); if (state.screen === 'select') renderDetailFoot(); });

    // title
    $('#title-menu').addEventListener('click', function (e) {
      var b = e.target.closest('[data-act]'); if (b) titleAction(b.dataset.act);
    });
    wireHoverFocus(screens.title);

    // select
    $('#song-list').addEventListener('click', function (e) {
      var li = e.target.closest('.song-card'); if (!li) return;
      select(+li.dataset.index);
    });
    $('#song-list').addEventListener('dblclick', function (e) {
      var li = e.target.closest('.song-card'); if (!li) return;
      select(+li.dataset.index, { silent: true });
      startSelected();
    });
    $('.song-list-wrap').addEventListener('wheel', onListWheel, { passive: false });
    $('#diff-tabs').addEventListener('click', function (e) {
      var t = e.target.closest('.diff-tab'); if (t) setDiff(t.dataset.diff);
    });
    $('#btn-play').addEventListener('click', function () { startSelected(); });
    $('#btn-song-menu').addEventListener('click', function () { openSongMenu(); });
    $('#btn-add').addEventListener('click', function () { sfx('uiSelect'); pickFiles(); });
    $('#btn-add-empty').addEventListener('click', function () { sfx('uiSelect'); pickFiles(); });
    $('#btn-settings').addEventListener('click', function () { sfx('uiSelect'); openSettings('select'); });
    $('#btn-sort').addEventListener('click', function () { cycleSort(); });
    $('#btn-select-back').addEventListener('click', function () { sfx('uiBack'); show('title', 'back'); });
    // select screen is driven by its own key map: never leave a clicked button focused (Space/Enter would re-click it)
    screens.select.addEventListener('click', function (e) {
      if (e.target.closest && e.target.closest('button')) setTimeout(function () {
        var ae = document.activeElement;
        if (ae && ae !== document.body && screens.select.contains(ae)) ae.blur();
      }, 0);
    });

    // file input
    $('#file-input').addEventListener('change', function (e) {
      var files = e.target.files;
      if (files && files.length) addFiles(files);
    });
    wireDragDrop();
    $('#chart-input').addEventListener('change', function (e) {
      var f = e.target.files && e.target.files[0];
      if (f) importChartFile(f); else importTarget = null;
    });

    // pause menu
    $('#pause-menu').addEventListener('click', function (e) {
      var b = e.target.closest('[data-act]'); if (b) pauseAction(b.dataset.act);
    });
    wireHoverFocus($('#pause-menu'));
    window.addEventListener('blur', autoPause);
    document.addEventListener('visibilitychange', function () { if (document.hidden) autoPause(); });

    // result
    $('#screen-result .result-actions').addEventListener('click', function (e) {
      var b = e.target.closest('[data-act]'); if (b) resultAction(b.dataset.act);
    });
    wireHoverFocus(screens.result);

    // settings
    $('#btn-settings-back').addEventListener('click', settingsBack);
    $('#btn-settings-reset').addEventListener('click', function () { sfx('uiSelect'); resetAllSettings(); });
    wireHoverFocus(screens.settings);
    document.addEventListener('pointerdown', function (e) {
      if (state.capture && !(e.target.closest && e.target.closest('.keycap'))) cancelCapture();
    });

    show('title', 'none');
    PB.Storage.ready().then(function (persistent) {
      if (!persistent) toast('브라우저 저장소를 사용할 수 없어 이번 세션에만 곡이 보관됩니다', 'err', 5000);
      return refreshLibrary();
    }).catch(function (err) {
      console.error(err);
      toast('라이브러리를 불러오지 못했어요', 'err');
    });
  }

  PB.UI = {
    init: init,
    show: function (n, d) { show(n, d); },
    addFiles: addFiles,
    refreshLibrary: refreshLibrary,
    toast: toast,
    _debug: function () {
      return {
        screen: state.screen,
        songs: state.songs.map(function (s) { return { id: s.id, title: s.title, artist: s.artist, offsetMs: s.offsetMs, best: s.best }; }),
        sel: state.sel,
        diff: state.diff,
        sort: state.sort,
        paused: !!(state.play && state.play.paused),
        hasGame: !!(state.play && state.play.game),
        modals: modalStack.length,
        cache: bufCache.map(function (e) { return e.id; }),
        capture: !!state.capture,
        calib: calib ? { phase: calib.phase, clicks: calib.clicks.slice(), taps: calib.taps.length, result: calib.result,
          timers: !!(calib.timer || calib.raf), nodes: calib.nodes.length } : null
      };
    }
  };

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();
