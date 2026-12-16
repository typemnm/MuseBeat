window.PB = window.PB || {};
/*
 * PB.Render — 원근 하이웨이 렌더러 (Canvas 2D).
 *   var r = PB.Render.create(canvas, { lanes, tapLabels, flickLabels, meta, bgDim, autoplay });
 *   r.frame(view)                          // 매 프레임
 *   r.press(lane, kind)                    // 레인 입력 피드백
 *   r.judge(lane, j, type, timing, combo)  // 판정 이펙트 (j: perfect|great|good|miss, timing: -1 early / 1 late / 0)
 *   r.banner(text) / r.setPaused(bool) / r.laneAt(clientX, clientY) / r.destroy()
 * 글로우는 전부 오프스크린 캔버스에 미리 그린 스프라이트를 'lighter' 합성으로 찍는다(shadowBlur는 사전 렌더 때만 사용).
 */
(function () {
  'use strict';

  var FONT = '"Pretendard","Noto Sans KR","Segoe UI",system-ui,sans-serif';
  var COL = {
    cyan: '#4de8ff', magenta: '#ff5fa8', lemon: '#ffe45c', violet: '#8a7dff', mint: '#7dffb8',
    text: '#eef3ff', gray: '#8d93ad', white: '#ffffff'
  };
  var RGB = {
    cyan: [77, 232, 255], magenta: [255, 95, 168], lemon: [255, 228, 92], violet: [138, 125, 255],
    mint: [125, 255, 184], gray: [141, 147, 173], white: [255, 255, 255]
  };
  var JCOL = { perfect: 'lemon', great: 'cyan', good: 'mint', miss: 'gray' };
  var JTEXT = { perfect: 'PERFECT', great: 'GREAT', good: 'GOOD', miss: 'MISS' };
  var DIFF = {
    easy: { label: 'EASY', col: 'mint' }, normal: { label: 'NORMAL', col: 'cyan' },
    hard: { label: 'HARD', col: 'magenta' }, expert: { label: 'EXPERT', col: 'violet' }
  };
  var MILESTONE_COLS = ['cyan', 'magenta', 'lemon', 'violet', 'mint'];

  function rgba(name, a) { var c = RGB[name] || RGB.white; return 'rgba(' + c[0] + ',' + c[1] + ',' + c[2] + ',' + a + ')'; }
  function clamp(v, a, b) { return v < a ? a : v > b ? b : v; }
  function easeOut(x) { x = clamp(x, 0, 1); return 1 - (1 - x) * (1 - x) * (1 - x); }

  function roundRect(c, x, y, w, h, r) {
    r = Math.min(r, w / 2, h / 2);
    c.beginPath();
    c.moveTo(x + r, y);
    c.lineTo(x + w - r, y); c.arcTo(x + w, y, x + w, y + r, r);
    c.lineTo(x + w, y + h - r); c.arcTo(x + w, y + h, x + w - r, y + h, r);
    c.lineTo(x + r, y + h); c.arcTo(x, y + h, x, y + h - r, r);
    c.lineTo(x, y + r); c.arcTo(x, y, x + r, y, r);
    c.closePath();
  }

  function create(canvas, opts) {
    opts = opts || {};
    var NL = opts.lanes || 6;
    var meta = opts.meta || {};
    var bgDim = opts.bgDim == null ? 0.5 : opts.bgDim;
    var tapLabels = opts.tapLabels || [];
    var flickLabels = opts.flickLabels || [];
    var autoplay = !!opts.autoplay;

    var ctx = canvas.getContext('2d', { alpha: false });
    canvas.style.display = 'block';
    canvas.style.width = '100%';
    canvas.style.height = '100%';

    var W = 0, H = 0, DPR = 1;
    var L = {};          // 레이아웃
    var S = {};          // 스프라이트
    var bgLayer = null, hwLayer = null;
    var grad = {};
    var alive = true;
    var paused = false;
    var lastNow = 0;

    // 상태
    var beam = [], beamCol = [], laneFlash = [], laneFlashCol = [];
    for (var i = 0; i < NL; i++) { beam.push(0); beamCol.push('cyan'); laneFlash.push(0); laneFlashCol.push('lemon'); }
    var popup = { j: null, timing: 0, t0: -10 };
    var comboPulseT = -10, comboShown = 0;
    var edge = { t0: -10, col: 'cyan' };
    var bannerInfo = { text: null, t0: 0 };
    var dispScore = 0;
    var drawStart = 0;
    var lastSong = -1e9;
    var titleCache = { w: -1, title: '', artist: '' };

    // 오브젝트 풀
    var RINGS = 32, PARTS = 700, PILLARS = 16;
    var rings = [], parts = [], pillars = [];
    for (i = 0; i < RINGS; i++) rings.push({ on: false, x: 0, y: 0, w: 0, col: 'white', t0: 0, dur: 0.4 });
    for (i = 0; i < PARTS; i++) parts.push({ on: false, x: 0, y: 0, vx: 0, vy: 0, life: 0, age: 0, size: 0, col: 'white', grav: 0 });
    for (i = 0; i < PILLARS; i++) pillars.push({ on: false, lane: 0, t0: 0 });
    var ringIdx = 0, partIdx = 0, pillarIdx = 0;

    // 배경 프리즘 파편
    var shards = [];
    (function () {
      var seed = 12345;
      function r() { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed / 0x7fffffff; }
      var cols = ['cyan', 'magenta', 'violet', 'lemon', 'mint', 'violet', 'cyan', 'magenta', 'violet', 'cyan'];
      for (var k = 0; k < cols.length; k++) {
        var side = k % 2 === 0 ? r() * 0.26 : 0.74 + r() * 0.26;
        shards.push({ x: side, y: r(), size: 0.035 + r() * 0.06, rot: r() * 6.28, vr: (r() - 0.5) * 0.25,
          vx: (r() - 0.5) * 0.006, vy: -0.004 - r() * 0.01, col: cols[k], a: 0.35 + r() * 0.45 });
      }
    })();

    /* ---------------- layout & sprites ---------------- */
    function makeCanvas(wCss, hCss) {
      var c = document.createElement('canvas');
      c.width = Math.max(1, Math.ceil(wCss * DPR));
      c.height = Math.max(1, Math.ceil(hCss * DPR));
      var g = c.getContext('2d');
      g.setTransform(DPR, 0, 0, DPR, 0, 0);
      return { c: c, g: g, w: wCss, h: hCss };
    }

    function proj(s) { return 1 / (1 + L.k * s); }
    function yAt(s) { return L.vpY + (L.judgeY - L.vpY) * proj(s); }
    function xAt(lanePos, s) { return L.cx + (lanePos * L.laneW - L.Wn / 2) * proj(s); }

    function layout() {
      L.cx = W / 2;
      L.judgeY = Math.round(H * 0.80);
      L.Wn = Math.min(W * 0.92, H * 1.0);
      L.laneW = L.Wn / NL;
      L.k = 2.0;
      L.topY = H * 0.075;
      var fs = 1 / (1 + L.k);
      L.vpY = (L.topY - L.judgeY * fs) / (1 - fs);
      var fb = (H - L.vpY) / (L.judgeY - L.vpY);
      L.sBottom = (1 / fb - 1) / L.k;
      L.noteH = clamp(L.laneW * 0.16, 10, 26);
      L.noteW = L.laneW * 0.88;
      L.unit = Math.min(W, H * 16 / 9) / 1280; // UI 스케일
      L.keyY = L.judgeY + (H - L.judgeY) * 0.5;
    }

    function glowSprite(col, size) {
      var s = makeCanvas(size, size), g = s.g, r = size / 2;
      var gr = g.createRadialGradient(r, r, 0, r, r, r);
      gr.addColorStop(0, 'rgba(255,255,255,1)');
      gr.addColorStop(0.12, rgba(col, 0.95));
      gr.addColorStop(0.4, rgba(col, 0.32));
      gr.addColorStop(1, rgba(col, 0));
      g.fillStyle = gr; g.fillRect(0, 0, size, size);
      return s;
    }

    function softSprite(col, size) { // 중심 흰색 없이 부드러운 색 글로우
      var s = makeCanvas(size, size), g = s.g, r = size / 2;
      var gr = g.createRadialGradient(r, r, 0, r, r, r);
      gr.addColorStop(0, rgba(col, 0.75));
      gr.addColorStop(0.45, rgba(col, 0.25));
      gr.addColorStop(1, rgba(col, 0));
      g.fillStyle = gr; g.fillRect(0, 0, size, size);
      return s;
    }

    function ringSprite(col, size) {
      var s = makeCanvas(size, size), g = s.g, r = size / 2;
      g.globalCompositeOperation = 'lighter';
      g.shadowColor = rgba(col, 1); g.shadowBlur = size * 0.08;
      g.strokeStyle = rgba(col, 0.9); g.lineWidth = size * 0.035;
      g.beginPath(); g.arc(r, r, r * 0.72, 0, Math.PI * 2); g.stroke();
      g.shadowBlur = 0;
      g.strokeStyle = 'rgba(255,255,255,0.9)'; g.lineWidth = size * 0.012;
      g.beginPath(); g.arc(r, r, r * 0.72, 0, Math.PI * 2); g.stroke();
      return s;
    }

    function noteSprite(col, w, h, kind) {
      var pad = Math.ceil(h * 0.9);
      var s = makeCanvas(w + pad * 2, h + pad * 2), g = s.g;
      s.pad = pad; s.iw = w; s.ih = h;
      var x = pad, y = pad, r = h / 2;
      // 바깥 글로우 (사전 렌더라서 shadowBlur 사용 OK)
      g.save();
      g.shadowColor = rgba(col, kind === 'miss' ? 0.0 : 0.95);
      g.shadowBlur = h * 0.9;
      roundRect(g, x, y, w, h, r);
      g.fillStyle = rgba(col, 1);
      g.fill();
      g.restore();
      // 몸통 그라디언트
      var gr = g.createLinearGradient(0, y, 0, y + h);
      var c = RGB[col];
      gr.addColorStop(0, 'rgb(' + Math.round(c[0] * 0.45 + 140) + ',' + Math.round(c[1] * 0.45 + 140) + ',' + Math.round(c[2] * 0.45 + 140) + ')');
      gr.addColorStop(0.45, rgba(col, 1));
      gr.addColorStop(1, 'rgb(' + Math.round(c[0] * 0.55) + ',' + Math.round(c[1] * 0.55) + ',' + Math.round(c[2] * 0.6) + ')');
      roundRect(g, x, y, w, h, r);
      g.fillStyle = gr; g.fill();
      // 굴절 하이라이트 띠
      var hg = g.createLinearGradient(x, 0, x + w, 0);
      hg.addColorStop(0, 'rgba(255,255,255,0)');
      hg.addColorStop(0.3, 'rgba(255,255,255,0.95)');
      hg.addColorStop(0.7, 'rgba(255,255,255,0.95)');
      hg.addColorStop(1, 'rgba(255,255,255,0)');
      roundRect(g, x + w * 0.1, y + h * 0.16, w * 0.8, Math.max(1.5, h * 0.2), h * 0.1);
      g.fillStyle = hg; g.fill();
      // 테두리
      roundRect(g, x + 0.5, y + 0.5, w - 1, h - 1, r);
      g.strokeStyle = 'rgba(255,255,255,0.7)'; g.lineWidth = 1; g.stroke();
      // 홀드 머리: 가운데 다이아몬드 마크
      if (kind === 'hold') {
        g.fillStyle = 'rgba(255,255,255,0.95)';
        g.beginPath();
        var mx = x + w / 2, my = y + h / 2, d = h * 0.28;
        g.moveTo(mx - d * 1.6, my); g.lineTo(mx, my - d); g.lineTo(mx + d * 1.6, my); g.lineTo(mx, my + d);
        g.closePath(); g.fill();
      }
      return s;
    }

    function chevronSprite(col, w) {
      var h = w * 0.5, pad = Math.ceil(w * 0.25);
      var s = makeCanvas(w + pad * 2, h + pad * 2), g = s.g;
      s.pad = pad; s.iw = w; s.ih = h;
      g.lineJoin = 'round'; g.lineCap = 'round';
      g.shadowColor = rgba(col, 1); g.shadowBlur = w * 0.18;
      g.strokeStyle = rgba(col, 1); g.lineWidth = w * 0.13;
      g.beginPath(); g.moveTo(pad + w * 0.08, pad + h * 0.92); g.lineTo(pad + w * 0.5, pad + h * 0.12); g.lineTo(pad + w * 0.92, pad + h * 0.92); g.stroke();
      g.shadowBlur = 0;
      g.strokeStyle = 'rgba(255,255,255,0.95)'; g.lineWidth = w * 0.05;
      g.stroke();
      return s;
    }

    function pillarSprite(col, w, h) {
      var s = makeCanvas(w, h), g = s.g;
      var gx = g.createLinearGradient(0, 0, w, 0);
      gx.addColorStop(0, rgba(col, 0));
      gx.addColorStop(0.35, rgba(col, 0.55));
      gx.addColorStop(0.5, 'rgba(255,255,255,0.95)');
      gx.addColorStop(0.65, rgba(col, 0.55));
      gx.addColorStop(1, rgba(col, 0));
      g.fillStyle = gx; g.fillRect(0, 0, w, h);
      g.globalCompositeOperation = 'destination-in';
      var gy = g.createLinearGradient(0, 0, 0, h);
      gy.addColorStop(0, 'rgba(0,0,0,0)');
      gy.addColorStop(0.55, 'rgba(0,0,0,0.85)');
      gy.addColorStop(1, 'rgba(0,0,0,1)');
      g.fillStyle = gy; g.fillRect(0, 0, w, h);
      return s;
    }

    function shardSprite(col, size) {
      var s = makeCanvas(size, size), g = s.g, r = size / 2;
      var p = [[r, size * 0.06], [size * 0.94, size * 0.82], [size * 0.1, size * 0.9]];
      var gr = g.createLinearGradient(0, 0, size, size);
      gr.addColorStop(0, rgba(col, 0.32));
      gr.addColorStop(0.5, 'rgba(255,255,255,0.10)');
      gr.addColorStop(1, rgba(col, 0.04));
      g.beginPath(); g.moveTo(p[0][0], p[0][1]); g.lineTo(p[1][0], p[1][1]); g.lineTo(p[2][0], p[2][1]); g.closePath();
      g.fillStyle = gr; g.fill();
      g.strokeStyle = rgba(col, 0.55); g.lineWidth = 1; g.stroke();
      g.beginPath(); g.moveTo(p[0][0], p[0][1]); g.lineTo(r * 1.02, size * 0.86);
      g.strokeStyle = 'rgba(255,255,255,0.18)'; g.stroke();
      return s;
    }

    function edgeSprite(col) {
      var w = 320, h = 180;
      var s = makeCanvas(w / DPR, h / DPR); // 저해상도 — 늘려서 그림
      var g = s.g;
      g.setTransform(1, 0, 0, 1, 0, 0);
      var gr = g.createRadialGradient(w / 2, h / 2, h * 0.35, w / 2, h / 2, w * 0.62);
      gr.addColorStop(0, rgba(col, 0));
      gr.addColorStop(0.7, rgba(col, 0.25));
      gr.addColorStop(1, rgba(col, 0.75));
      g.fillStyle = gr; g.fillRect(0, 0, w, h);
      return s;
    }

    function buildSprites() {
      S = {};
      var gs = Math.round(clamp(L.laneW * 1.1, 48, 160));
      S.glow = {}; S.soft = {}; S.ring = {}; S.edge = {}; S.shard = {};
      ['cyan', 'magenta', 'lemon', 'violet', 'mint', 'gray', 'white'].forEach(function (c) {
        S.glow[c] = glowSprite(c, gs);
        S.soft[c] = softSprite(c, gs);
        S.ring[c] = ringSprite(c, Math.round(gs * 1.4));
      });
      MILESTONE_COLS.forEach(function (c) { S.edge[c] = edgeSprite(c); });
      ['cyan', 'magenta', 'violet', 'lemon', 'mint'].forEach(function (c) { S.shard[c] = shardSprite(c, 160); });
      var nw = Math.round(L.noteW), nh = Math.round(L.noteH);
      S.tap = noteSprite('cyan', nw, nh, 'tap');
      S.flick = noteSprite('magenta', nw, nh, 'flick');
      S.hold = noteSprite('mint', nw, nh, 'hold');
      S.tail = noteSprite('mint', Math.round(nw * 0.82), Math.round(nh * 0.7), 'tail');
      S.missTap = noteSprite('gray', nw, nh, 'miss');
      S.missTail = noteSprite('gray', Math.round(nw * 0.82), Math.round(nh * 0.7), 'miss');
      S.bigRing = {};
      ['cyan', 'magenta', 'lemon'].forEach(function (c) { S.bigRing[c] = ringSprite(c, Math.round(clamp(H * 0.6, 200, 900))); });
      S.chev = chevronSprite('magenta', Math.round(L.laneW * 0.4));
      S.pillar = pillarSprite('magenta', Math.round(L.laneW * 0.9), Math.round(H * 0.6));
      // 판정선 글로우 띠
      var jl = makeCanvas(L.Wn + 120, 80), g = jl.g;
      var gy = g.createLinearGradient(0, 0, 0, 80);
      gy.addColorStop(0, 'rgba(77,232,255,0)');
      gy.addColorStop(0.5, 'rgba(160,240,255,0.55)');
      gy.addColorStop(1, 'rgba(77,232,255,0)');
      g.fillStyle = gy; g.fillRect(0, 0, L.Wn + 120, 80);
      g.globalCompositeOperation = 'destination-in';
      var gx = g.createLinearGradient(0, 0, L.Wn + 120, 0);
      gx.addColorStop(0, 'rgba(0,0,0,0)'); gx.addColorStop(0.12, 'rgba(0,0,0,1)');
      gx.addColorStop(0.88, 'rgba(0,0,0,1)'); gx.addColorStop(1, 'rgba(0,0,0,0)');
      g.fillStyle = gx; g.fillRect(0, 0, L.Wn + 120, 80);
      S.judge = jl;
    }

    function buildGradients() {
      grad = {};
      var yTop = yAt(0.55);
      ['cyan', 'magenta', 'lemon', 'mint', 'white', 'gray'].forEach(function (c) {
        var g = ctx.createLinearGradient(0, L.judgeY, 0, yTop);
        g.addColorStop(0, rgba(c, 0.42));
        g.addColorStop(0.35, rgba(c, 0.14));
        g.addColorStop(1, rgba(c, 0));
        grad['beam_' + c] = g;
      });
      var pg = ctx.createLinearGradient(0, 0, W, 0);
      pg.addColorStop(0, COL.cyan); pg.addColorStop(0.5, COL.violet); pg.addColorStop(1, COL.magenta);
      grad.progress = pg;
      var bg = ctx.createLinearGradient(W * 0.25, 0, W * 0.75, 0);
      bg.addColorStop(0, COL.cyan); bg.addColorStop(0.35, COL.violet); bg.addColorStop(0.65, COL.magenta); bg.addColorStop(1, COL.lemon);
      grad.prism = bg;
      var hb = ctx.createLinearGradient(0, yAt(0), 0, yAt(1));
      hb.addColorStop(0, 'rgba(125,255,184,0.34)'); hb.addColorStop(1, 'rgba(125,255,184,0.16)');
      grad.holdBody = hb;
      var hba = ctx.createLinearGradient(0, yAt(0), 0, yAt(1));
      hba.addColorStop(0, 'rgba(200,255,228,0.62)'); hba.addColorStop(1, 'rgba(125,255,184,0.3)');
      grad.holdBodyActive = hba;
      var jg = ctx.createLinearGradient(xAt(0, 0), 0, xAt(NL, 0), 0);
      jg.addColorStop(0, COL.cyan); jg.addColorStop(0.5, '#ffffff'); jg.addColorStop(1, COL.magenta);
      grad.judgeLine = jg;
    }

    function buildBg() {
      bgLayer = makeCanvas(W, H);
      var g = bgLayer.g;
      var gr = g.createLinearGradient(0, 0, 0, H);
      gr.addColorStop(0, '#0b1026'); gr.addColorStop(1, '#1a1446');
      g.fillStyle = gr; g.fillRect(0, 0, W, H);
      // 소실점 부근 은은한 바이올렛 안개
      var rg = g.createRadialGradient(W / 2, L.topY, 0, W / 2, L.topY, Math.max(W, H) * 0.6);
      rg.addColorStop(0, 'rgba(138,125,255,0.28)');
      rg.addColorStop(0.5, 'rgba(138,125,255,0.07)');
      rg.addColorStop(1, 'rgba(138,125,255,0)');
      g.fillStyle = rg; g.fillRect(0, 0, W, H);
      // 별
      var seed = 777;
      function r() { seed = (seed * 16807) % 2147483647; return seed / 2147483647; }
      var n = Math.round(W * H / 9000);
      for (var i = 0; i < n; i++) {
        var x = r() * W, y = r() * H * 0.9, a = 0.15 + r() * 0.55, sz = r() < 0.9 ? 1 : 1.8;
        g.fillStyle = 'rgba(230,235,255,' + a.toFixed(2) + ')';
        g.fillRect(x, y, sz, sz);
      }
      // 비네트
      var vg = g.createRadialGradient(W / 2, H * 0.55, Math.min(W, H) * 0.35, W / 2, H * 0.55, Math.max(W, H) * 0.8);
      vg.addColorStop(0, 'rgba(3,4,14,0)'); vg.addColorStop(1, 'rgba(3,4,14,0.6)');
      g.fillStyle = vg; g.fillRect(0, 0, W, H);
      // 배경 어둡게 (bgDim)
      if (bgDim > 0) { g.fillStyle = 'rgba(2,3,10,' + (bgDim * 0.55).toFixed(3) + ')'; g.fillRect(0, 0, W, H); }
    }

    function hwPath(g, s0, s1, l0, l1) {
      g.beginPath();
      g.moveTo(xAt(l0, s1), yAt(s1)); g.lineTo(xAt(l1, s1), yAt(s1));
      g.lineTo(xAt(l1, s0), yAt(s0)); g.lineTo(xAt(l0, s0), yAt(s0));
      g.closePath();
    }

    function buildHighway() {
      hwLayer = makeCanvas(W, H);
      var g = hwLayer.g;
      var sB = L.sBottom - 0.01, yT = yAt(1);
      // 바닥면
      var gr = g.createLinearGradient(0, yT, 0, H);
      gr.addColorStop(0, 'rgba(14,16,48,0.35)');
      gr.addColorStop(0.55, 'rgba(14,16,46,0.78)');
      gr.addColorStop((L.judgeY - yT) / (H - yT), 'rgba(18,20,56,0.9)');
      gr.addColorStop(1, 'rgba(8,9,26,0.96)');
      hwPath(g, sB, 1, 0, NL);
      g.fillStyle = gr; g.fill();
      // 교차 레인 음영
      for (var l = 0; l < NL; l++) {
        if (l % 2) continue;
        hwPath(g, 0, 1, l, l + 1);
        g.fillStyle = 'rgba(120,130,255,0.035)'; g.fill();
      }
      // 레인 구분선
      for (l = 1; l < NL; l++) {
        var lg = g.createLinearGradient(0, yT, 0, L.judgeY);
        var center = l === NL / 2;
        lg.addColorStop(0, 'rgba(180,195,255,0)');
        lg.addColorStop(1, center ? 'rgba(200,210,255,0.34)' : 'rgba(180,195,255,0.18)');
        g.strokeStyle = lg; g.lineWidth = center ? 1.5 : 1;
        g.beginPath(); g.moveTo(xAt(l, 1), yT); g.lineTo(xAt(l, 0), L.judgeY); g.stroke();
        g.strokeStyle = 'rgba(180,195,255,0.07)';
        g.beginPath(); g.moveTo(xAt(l, 0), L.judgeY); g.lineTo(xAt(l, sB), H); g.stroke();
      }
      // 가장자리 — 프리즘 그라디언트 라인 + 글로우
      var sides = [[0, 'cyan'], [NL, 'magenta']];
      for (var k = 0; k < sides.length; k++) {
        var lp = sides[k][0], c = sides[k][1];
        var eg = g.createLinearGradient(0, yT, 0, H);
        eg.addColorStop(0, rgba('violet', 0));
        eg.addColorStop(0.35, rgba('violet', 0.55));
        eg.addColorStop((L.judgeY - yT) / (H - yT), rgba(c, 1));
        eg.addColorStop(1, rgba(c, 0.25));
        for (var p = 3; p >= 0; p--) {
          g.strokeStyle = eg;
          g.globalAlpha = p === 0 ? 1 : 0.12 / p;
          g.lineWidth = p === 0 ? 1.6 : 2 + p * 4;
          g.beginPath(); g.moveTo(xAt(lp, 1), yT); g.lineTo(xAt(lp, sB), H); g.stroke();
        }
        g.globalAlpha = 1;
      }
      // 판정선 아래 키 가이드 영역
      var kg = g.createLinearGradient(0, L.judgeY, 0, H);
      kg.addColorStop(0, 'rgba(77,232,255,0.06)'); kg.addColorStop(1, 'rgba(77,232,255,0)');
      hwPath(g, sB, 0, 0, NL); g.fillStyle = kg; g.fill();
      // 키 캡
      var sK = (1 / ((L.keyY - L.vpY) / (L.judgeY - L.vpY)) - 1) / L.k;
      var fK = proj(sK);
      var capW = clamp(L.laneW * 0.36 * fK, 26, 54), capH = clamp(capW * 0.78, 22, 40);
      var fsz = Math.round(capH * 0.5);
      g.textAlign = 'center'; g.textBaseline = 'middle';
      for (l = 0; l < NL; l++) {
        var x = xAt(l + 0.5, sK), y = L.keyY - capH * 0.15;
        roundRect(g, x - capW / 2, y - capH / 2, capW, capH, 7);
        g.fillStyle = 'rgba(238,243,255,0.06)'; g.fill();
        g.strokeStyle = 'rgba(238,243,255,0.28)'; g.lineWidth = 1; g.stroke();
        g.fillStyle = 'rgba(238,243,255,0.92)';
        g.font = '700 ' + fsz + 'px ' + FONT;
        g.fillText(tapLabels[l] || '', x, y + 1);
        if (flickLabels[l]) {
          g.font = '700 ' + Math.round(fsz * 0.72) + 'px ' + FONT;
          g.fillStyle = rgba('magenta', 0.85);
          g.fillText('▲ ' + flickLabels[l], x, y + capH * 0.5 + fsz * 0.85);
        }
      }
    }

    function resize() {
      var parent = canvas.parentElement;
      var w = parent ? parent.clientWidth : window.innerWidth;
      var h = parent ? parent.clientHeight : window.innerHeight;
      if (!w || !h) { w = canvas.clientWidth || window.innerWidth; h = canvas.clientHeight || window.innerHeight; }
      var dpr = Math.min(window.devicePixelRatio || 1, 2);
      if (w === W && h === H && dpr === DPR) return false;
      W = w; H = h; DPR = dpr;
      canvas.width = Math.round(W * DPR);
      canvas.height = Math.round(H * DPR);
      layout();
      buildSprites();
      buildGradients();
      buildBg();
      buildHighway();
      titleCache.w = -1;
      return true;
    }

    /* ---------------- effects ---------------- */
    function spawnParticles(x, y, col, n, speed, up) {
      var u = L.unit;
      for (var k = 0; k < n; k++) {
        var p = parts[partIdx]; partIdx = (partIdx + 1) % PARTS;
        var ang = up ? -Math.PI / 2 + (Math.random() - 0.5) * 2.2 : Math.random() * Math.PI * 2;
        var sp = (0.35 + Math.random() * 0.65) * speed * u;
        p.on = true; p.x = x + (Math.random() - 0.5) * L.laneW * 0.5; p.y = y;
        p.vx = Math.cos(ang) * sp; p.vy = Math.sin(ang) * sp;
        p.life = 0.35 + Math.random() * 0.35; p.age = 0;
        p.size = (6 + Math.random() * 10) * u; p.col = Math.random() < 0.3 ? 'white' : col;
        p.grav = 700 * u;
      }
    }

    function spawnRing(x, y, w, col, dur) {
      var r = rings[ringIdx]; ringIdx = (ringIdx + 1) % RINGS;
      r.on = true; r.x = x; r.y = y; r.w = w; r.col = col; r.t0 = lastNow; r.dur = dur || 0.38;
    }

    /* ---------------- drawing helpers ---------------- */
    function drawSprite(spr, x, y, w, h, alpha) {
      if (alpha <= 0.003) return;
      ctx.globalAlpha = alpha > 1 ? 1 : alpha;
      ctx.drawImage(spr.c, x - w / 2, y - h / 2, w, h);
    }

    function drawNoteSprite(spr, lanePos, s, alpha) {
      var f = proj(s), y = yAt(s), x = xAt(lanePos, s);
      var w = (spr.iw + spr.pad * 2) * f, h = (spr.ih + spr.pad * 2) * f;
      ctx.globalAlpha = alpha;
      ctx.drawImage(spr.c, x - w / 2, y - h / 2, w, h);
    }

    function setFont(weight, size) { ctx.font = weight + ' ' + Math.round(size) + 'px ' + FONT; }
    function spacing(px) { if ('letterSpacing' in ctx) ctx.letterSpacing = px + 'px'; }

    /* ---------------- frame ---------------- */
    function frame(v) {
      if (!alive) return;
      resize();
      var now = performance.now() / 1000;
      var dt = lastNow ? Math.min(0.1, now - lastNow) : 0.016;
      lastNow = now;
      var t = v.songTime, ap = v.approach;
      if (t < lastSong - 0.5) drawStart = 0;
      lastSong = t;

      ctx.setTransform(DPR, 0, 0, DPR, 0, 0);
      ctx.globalAlpha = 1;
      ctx.globalCompositeOperation = 'source-over';
      ctx.drawImage(bgLayer.c, 0, 0, W, H);

      // 비트 펄스
      var pulse = 0, beatIdx = 0;
      if (v.beatLen > 0 && t > -0.5) {
        var bp = (t - v.beatPhase) / v.beatLen;
        beatIdx = Math.floor(bp);
        pulse = Math.exp(-(bp - beatIdx) * 5);
        if (v.state !== 'playing') pulse *= 0.3;
      }
      var bgVis = 1 - bgDim * 0.7;
      ctx.globalCompositeOperation = 'lighter';
      var sg = S.soft.violet;
      drawSprite(sg, L.cx, L.topY + H * 0.02, W * 0.95, H * 0.42, (0.22 + 0.22 * pulse) * bgVis);
      // 프리즘 파편
      for (var i = 0; i < shards.length; i++) {
        var sh = shards[i];
        sh.y += sh.vy * dt; sh.x += sh.vx * dt; sh.rot += sh.vr * dt;
        if (sh.y < -0.12) { sh.y = 1.12; }
        if (sh.x < -0.1) sh.x = 1.1; else if (sh.x > 1.1) sh.x = -0.1;
        var size = sh.size * Math.max(W, H) * (1 + pulse * 0.04);
        ctx.save();
        ctx.translate(sh.x * W, sh.y * H);
        ctx.rotate(sh.rot);
        ctx.globalAlpha = sh.a * bgVis * (0.75 + 0.25 * pulse);
        ctx.drawImage(S.shard[sh.col].c, -size / 2, -size / 2, size, size);
        ctx.restore();
      }
      ctx.globalCompositeOperation = 'source-over';
      ctx.globalAlpha = 1;
      ctx.drawImage(hwLayer.c, 0, 0, W, H);

      // 레인 빔 / 플래시
      for (var l = 0; l < NL; l++) {
        if (v.laneDown[l]) beam[l] = 1;
        else beam[l] *= Math.exp(-dt * 14);
        laneFlash[l] *= Math.exp(-dt * 9);
      }
      ctx.globalCompositeOperation = 'lighter';
      for (l = 0; l < NL; l++) {
        var a = Math.max(beam[l] * 0.85, laneFlash[l]);
        if (a < 0.01) continue;
        var c = laneFlash[l] > beam[l] * 0.85 ? laneFlashCol[l] : beamCol[l];
        ctx.globalAlpha = a;
        ctx.fillStyle = grad['beam_' + c] || grad.beam_cyan;
        ctx.beginPath();
        ctx.moveTo(xAt(l + 0.02, 0.55), yAt(0.55)); ctx.lineTo(xAt(l + 0.98, 0.55), yAt(0.55));
        ctx.lineTo(xAt(l + 0.98, 0), L.judgeY); ctx.lineTo(xAt(l + 0.02, 0), L.judgeY);
        ctx.closePath(); ctx.fill();
      }
      ctx.globalCompositeOperation = 'source-over';

      // 비트 라인
      if (v.beatLen > 0) {
        var b0 = Math.ceil((t - v.beatPhase) / v.beatLen);
        var b1 = Math.floor((t + ap - v.beatPhase) / v.beatLen);
        if (b1 - b0 < 64) {
          ctx.lineWidth = 1;
          for (var b = b0; b <= b1; b++) {
            var bt = v.beatPhase + b * v.beatLen;
            var s = (bt - t) / ap;
            if (s < 0 || s > 1) continue;
            var down = ((b % 4) + 4) % 4 === 0;
            var ba = (down ? 0.3 : 0.13) * (1 - s * 0.7) * Math.min(1, (1 - s) * 8);
            ctx.strokeStyle = down ? 'rgba(200,190,255,' + ba.toFixed(3) + ')' : 'rgba(170,185,255,' + ba.toFixed(3) + ')';
            ctx.lineWidth = down ? 1.6 * proj(s) + 0.5 : 1;
            var yy = yAt(s);
            ctx.beginPath(); ctx.moveTo(xAt(0, s), yy); ctx.lineTo(xAt(NL, s), yy); ctx.stroke();
          }
        }
      }

      // 판정선
      ctx.globalCompositeOperation = 'lighter';
      var jx0 = xAt(0, 0), jx1 = xAt(NL, 0);
      drawSprite(S.judge, L.cx, L.judgeY, (jx1 - jx0) + 120, 60 + pulse * 14, 0.55 + 0.35 * pulse);
      ctx.globalCompositeOperation = 'source-over';
      ctx.globalAlpha = 1;
      ctx.fillStyle = grad.judgeLine;
      ctx.fillRect(jx0, L.judgeY - 1.5, jx1 - jx0, 3);

      // 노트
      drawCombo(v, now);
      drawNotes(v, t, ap, now);

      // 이펙트
      ctx.globalCompositeOperation = 'lighter';
      drawEffects(dt, now, v);
      ctx.globalCompositeOperation = 'source-over';
      ctx.globalAlpha = 1;

      // HUD
      drawHud(v, dt, now, pulse);

      ctx.globalAlpha = 1;
      ctx.globalCompositeOperation = 'source-over';
    }

    function drawNotes(v, t, ap, now) {
      var notes = v.notes, n, k;
      while (drawStart < notes.length) {
        n = notes[drawStart];
        if (n.done && n.end < t - 0.8) drawStart++;
        else break;
      }
      var limit = t + ap * 1.02;
      var endIdx = drawStart;
      while (endIdx < notes.length && notes[endIdx].t <= limit) endIdx++;
      var fadeFar = function (s) { return clamp((1.02 - s) / 0.12, 0, 1); };
      var chevPhase = (now * 1.8) % 1;

      for (k = endIdx - 1; k >= drawStart; k--) {
        n = notes[k];
        var s = (n.t - t) / ap;
        var lp = n.lane + 0.5;
        if (n.type === 'hold') {
          var missed = n.head === 'miss' || n.tail === 'miss';
          if (n.done && !missed) continue;
          var sEnd = (n.end - t) / ap;
          var sHead = n.holding ? 0 : s;
          if (missed && sEnd < L.sBottom) continue;
          var sa = Math.max(sHead, L.sBottom), sb = Math.min(sEnd, 1);
          if (sb > sa) {
            var fadeA = missed ? 0.5 : 1;
            ctx.globalAlpha = fadeA;
            ctx.beginPath();
            ctx.moveTo(xAt(n.lane + 0.14, sb), yAt(sb)); ctx.lineTo(xAt(n.lane + 0.86, sb), yAt(sb));
            ctx.lineTo(xAt(n.lane + 0.86, sa), yAt(sa)); ctx.lineTo(xAt(n.lane + 0.14, sa), yAt(sa));
            ctx.closePath();
            if (missed) ctx.fillStyle = 'rgba(140,147,173,0.22)';
            else if (n.holding) ctx.fillStyle = grad.holdBodyActive;
            else ctx.fillStyle = grad.holdBody;
            if (!missed && !n.holding) ctx.globalAlpha = fadeFar(sb);
            ctx.fill();
            // 가장자리/중심선
            ctx.lineWidth = 1.2;
            ctx.strokeStyle = missed ? 'rgba(170,175,200,0.35)' : n.holding ? 'rgba(220,255,236,0.95)' : 'rgba(125,255,184,0.75)';
            ctx.beginPath();
            ctx.moveTo(xAt(n.lane + 0.14, sb), yAt(sb)); ctx.lineTo(xAt(n.lane + 0.14, sa), yAt(sa));
            ctx.moveTo(xAt(n.lane + 0.86, sb), yAt(sb)); ctx.lineTo(xAt(n.lane + 0.86, sa), yAt(sa));
            ctx.stroke();
            if (!missed) {
              ctx.strokeStyle = n.holding ? 'rgba(255,255,255,0.9)' : 'rgba(200,255,225,0.45)';
              ctx.lineWidth = n.holding ? 2.2 : 1.2;
              ctx.beginPath(); ctx.moveTo(xAt(lp, sb), yAt(sb)); ctx.lineTo(xAt(lp, sa), yAt(sa)); ctx.stroke();
            }
          }
          if (sEnd <= 1.02 && sEnd >= L.sBottom) drawNoteSprite(missed ? S.missTail : S.tail, lp, sEnd, (missed ? 0.5 : 1) * fadeFar(sEnd));
          if (n.holding) {
            ctx.globalCompositeOperation = 'lighter';
            var hp = 0.75 + 0.25 * Math.sin(now * 30);
            drawSprite(S.glow.mint, xAt(lp, 0), L.judgeY, L.laneW * 1.4, L.laneW * 0.6, 0.8 * hp);
            ctx.globalCompositeOperation = 'source-over';
            drawNoteSprite(S.hold, lp, 0, 1);
          } else if (n.head === null && s <= 1.02) {
            drawNoteSprite(S.hold, lp, s, fadeFar(s));
          } else if (missed && n.head === 'miss' && s >= L.sBottom) {
            drawNoteSprite(S.missTap, lp, s, 0.5);
          }
          continue;
        }
        if (n.head === null) {
          if (s > 1.02 || s < L.sBottom) continue;
          var al = fadeFar(s);
          if (n.type === 'flick') {
            drawNoteSprite(S.flick, lp, s, al);
            // 위로 흐르는 셰브론
            var f = proj(s);
            for (var q = 0; q < 2; q++) {
              var ph = (chevPhase + q * 0.5) % 1;
              var cs = S.chev;
              var cw = (cs.iw + cs.pad * 2) * f, ch = (cs.ih + cs.pad * 2) * f;
              var cy = yAt(s) - (L.noteH * 0.9 + ph * L.noteH * 1.6) * f;
              ctx.globalAlpha = al * Math.sin(ph * Math.PI);
              ctx.drawImage(cs.c, xAt(lp, s) - cw / 2, cy - ch / 2, cw, ch);
            }
          } else {
            drawNoteSprite(S.tap, lp, s, al);
          }
        } else if (n.head === 'miss' && s >= L.sBottom) {
          drawNoteSprite(S.missTap, lp, s, 0.5 * clamp(1 + s / 0.15, 0, 1));
        }
      }
      ctx.globalAlpha = 1;
    }

    function drawEffects(dt, now, v) {
      var i, r, p;
      // 홀드 스파크
      for (var l = 0; l < NL; l++) {
        if (v.holding[l] && v.state === 'playing' && Math.random() < dt * 45) {
          spawnParticles(xAt(l + 0.5, 0), L.judgeY, Math.random() < 0.5 ? 'mint' : 'white', 1, 380, true);
        }
      }
      // 링
      for (i = 0; i < RINGS; i++) {
        r = rings[i];
        if (!r.on) continue;
        var e = (now - r.t0) / r.dur;
        if (e >= 1) { r.on = false; continue; }
        var gr = 0.45 + easeOut(e) * 1.0;
        var spr = S.ring[r.col];
        drawSprite(spr, r.x, r.y, r.w * gr, r.w * gr * 0.42, (1 - e) * (1 - e));
        if (e < 0.5) drawSprite(S.glow[r.col], r.x, r.y, r.w * 1.3, r.w * 0.55, (1 - e * 2) * 0.9);
      }
      // 플릭 빛기둥
      for (i = 0; i < PILLARS; i++) {
        p = pillars[i];
        if (!p.on) continue;
        var pe = (now - p.t0) / 0.5;
        if (pe >= 1) { p.on = false; continue; }
        var ph = H * (0.18 + 0.42 * easeOut(pe));
        var pw = L.laneW * (0.9 - pe * 0.5);
        ctx.globalAlpha = (1 - pe) * 0.95;
        ctx.drawImage(S.pillar.c, xAt(p.lane + 0.5, 0) - pw / 2, L.judgeY - ph - pe * H * 0.08, pw, ph);
      }
      // 파티클
      for (i = 0; i < PARTS; i++) {
        p = parts[i];
        if (!p.on) continue;
        p.age += dt;
        if (p.age >= p.life) { p.on = false; continue; }
        p.vy += p.grav * dt;
        p.vx *= 1 - 2.2 * dt; p.vy *= 1 - 1.2 * dt;
        p.x += p.vx * dt; p.y += p.vy * dt;
        var k = 1 - p.age / p.life;
        var sz = p.size * (0.4 + 0.6 * k);
        ctx.globalAlpha = k;
        ctx.drawImage(S.glow[p.col].c, p.x - sz / 2, p.y - sz / 2, sz, sz);
      }
      ctx.globalAlpha = 1;
    }

    function truncate(str, maxW) {
      if (!str) return '';
      if (ctx.measureText(str).width <= maxW) return str;
      var lo = 0, hi = str.length;
      while (lo < hi) {
        var mid = (lo + hi + 1) >> 1;
        if (ctx.measureText(str.slice(0, mid) + '…').width <= maxW) lo = mid; else hi = mid - 1;
      }
      return str.slice(0, lo) + '…';
    }

    function glassPanel(x, y, w, h, r) {
      roundRect(ctx, x, y, w, h, r);
      ctx.fillStyle = 'rgba(20,24,64,0.55)'; ctx.fill();
      ctx.fillStyle = 'rgba(255,255,255,0.04)'; ctx.fill();
      ctx.strokeStyle = 'rgba(238,243,255,0.2)'; ctx.lineWidth = 1; ctx.stroke();
    }

    function drawCombo(v, now) {
      var combo = v.combo;
      ctx.textBaseline = 'middle';
      if (combo !== comboShown) { if (combo > comboShown) comboPulseT = now; comboShown = combo; }
      if (combo >= 3 && v.state !== 'finished' && !bannerInfo.text && v.countdown <= 0 && !paused) {
        var pe = now - comboPulseT;
        var sc = 1 + 0.2 * Math.exp(-pe * 14);
        var cy = H * 0.31;
        var csz = H * 0.085;
        var ccol = combo >= 100 ? 'lemon' : combo >= 50 ? 'cyan' : 'violet';
        ctx.globalCompositeOperation = 'lighter';
        drawSprite(S.soft[ccol], L.cx, cy, csz * 4.2, csz * 1.9, 0.35 + 0.25 * Math.exp(-pe * 8));
        ctx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.translate(L.cx, cy);
        ctx.scale(sc, sc);
        setFont('800', csz);
        ctx.textAlign = 'center';
        ctx.globalAlpha = 0.92;
        ctx.fillStyle = COL.text;
        ctx.fillText(String(combo), 0, 0);
        ctx.restore();
        setFont('700', csz * 0.24); spacing(csz * 0.1);
        ctx.textAlign = 'center';
        ctx.globalAlpha = 0.85;
        ctx.fillStyle = rgba(ccol, 1);
        ctx.fillText('COMBO', L.cx + csz * 0.05, cy + csz * 0.68);
        spacing(0);
        ctx.globalAlpha = 1;
      }

    }

    function drawHud(v, dt, now, pulse) {
      var u = L.unit, t = v.songTime;
      ctx.textBaseline = 'middle';
      spacing(0);

      // 진행 바 (최상단)
      ctx.globalAlpha = 1;
      ctx.fillStyle = 'rgba(238,243,255,0.08)';
      ctx.fillRect(0, 0, W, 3);
      ctx.fillStyle = grad.progress;
      ctx.fillRect(0, 0, W * v.progress, 3);
      ctx.globalCompositeOperation = 'lighter';
      drawSprite(S.glow.white, W * v.progress, 1.5, 22, 14, 0.8);
      ctx.globalCompositeOperation = 'source-over';

      // 좌상단: 곡 정보
      var px = 18 * u + 4, py = 18 * u + 6;
      var pw = clamp(W * 0.27, 190, 360), ph = 68 * u + 10;
      if (titleCache.w !== pw) {
        titleCache.w = pw;
        setFont('700', 17 * u + 3); titleCache.title = truncate(meta.title || '제목 없음', pw - 28);
        setFont('500', 12 * u + 2); titleCache.artist = truncate(meta.artist || '', pw - 28);
      }
      glassPanel(px, py, pw, ph, 14);
      var dinfo = DIFF[meta.difficulty] || { label: String(meta.difficulty || '').toUpperCase(), col: 'cyan' };
      var rh = 16 * u + 5, rx = px + 14, ry = py - rh * 0.45;
      setFont('800', rh * 0.58);
      spacing(1.5);
      var lvTxt = dinfo.label + (meta.level != null ? '  Lv.' + meta.level : '');
      var rw = ctx.measureText(lvTxt).width + rh * 1.3;
      ctx.save();
      ctx.translate(rx, ry);
      ctx.transform(1, 0, -0.32, 1, 0, 0);
      ctx.fillStyle = rgba(dinfo.col, 1);
      ctx.fillRect(rh * 0.3, 0, rw, rh);
      ctx.fillStyle = 'rgba(255,255,255,0.35)';
      ctx.fillRect(rh * 0.3, 0, rw, rh * 0.32);
      ctx.restore();
      ctx.fillStyle = '#0b1026';
      ctx.textAlign = 'left';
      ctx.fillText(lvTxt, rx + rh * 0.5, ry + rh / 2 + 1);
      spacing(0);
      ctx.textAlign = 'left';
      setFont('700', 17 * u + 3);
      ctx.fillStyle = COL.text;
      ctx.fillText(titleCache.title, px + 14, py + ph * 0.5);
      setFont('500', 12 * u + 2);
      ctx.fillStyle = 'rgba(238,243,255,0.6)';
      ctx.fillText(titleCache.artist, px + 14, py + ph * 0.78);

      // 우상단: 점수
      dispScore += (v.score - dispScore) * Math.min(1, dt * 14);
      if (Math.abs(v.score - dispScore) < 1) dispScore = v.score;
      var sw = clamp(W * 0.22, 190, 300), sx = W - px - sw;
      glassPanel(sx, py, sw, ph, 14);
      setFont('700', 10 * u + 2);
      spacing(3);
      ctx.textAlign = 'left';
      ctx.fillStyle = rgba('cyan', 0.85);
      ctx.fillText('SCORE', sx + 14, py + ph * 0.24);
      spacing(0);
      ctx.textAlign = 'right';
      ctx.fillStyle = 'rgba(238,243,255,0.55)';
      setFont('600', 11 * u + 2);
      ctx.fillText(v.accuracy.toFixed(2) + '%', sx + sw - 14, py + ph * 0.24);
      var digits = String(Math.round(dispScore));
      while (digits.length < 7) digits = '0' + digits;
      var dsz = 30 * u + 6;
      setFont('800', dsz);
      var cell = dsz * 0.62;
      var lead = 0;
      while (lead < 6 && digits[lead] === '0') lead++;
      // 선행 0은 흐리게
      var right = sx + sw - 14, yy = py + ph * 0.64;
      for (var di = 6, x = right - cell / 2; di >= 0; di--, x -= cell) {
        ctx.fillStyle = di < lead ? 'rgba(238,243,255,0.22)' : COL.text;
        ctx.textAlign = 'center';
        ctx.fillText(digits[di], x, yy);
      }

      // AUTO 표시
      if (v.autoplay) {
        var aw = 112 * u + 10, ah = 24 * u + 4, ax = L.cx - aw / 2, ay = py + 2;
        roundRect(ctx, ax, ay, aw, ah, ah / 2);
        ctx.fillStyle = 'rgba(138,125,255,0.22)'; ctx.fill();
        ctx.strokeStyle = rgba('violet', 0.6 + 0.4 * Math.sin(now * 3)); ctx.lineWidth = 1.2; ctx.stroke();
        setFont('800', 11 * u + 2); spacing(3);
        ctx.textAlign = 'center'; ctx.fillStyle = COL.text;
        ctx.fillText('AUTO PLAY', L.cx + 1.5, ay + ah / 2 + 1);
        spacing(0);
      }

      // 판정 텍스트
      if (popup.j && !bannerInfo.text && v.countdown <= 0 && !paused) {
        var age = now - popup.t0;
        if (age < 0.6) {
          var jc = JCOL[popup.j];
          var jsz = H * 0.05;
          var jy = H * 0.52;
          var js = 1 + 0.35 * Math.exp(-age * 22);
          var ja = age < 0.42 ? 1 : 1 - (age - 0.42) / 0.18;
          ctx.globalCompositeOperation = 'lighter';
          drawSprite(S.soft[jc], L.cx, jy, jsz * 6, jsz * 1.6, 0.4 * ja);
          ctx.globalCompositeOperation = 'source-over';
          ctx.save();
          ctx.translate(L.cx, jy);
          ctx.scale(js, js);
          setFont('800', jsz); spacing(jsz * 0.12);
          ctx.textAlign = 'center';
          ctx.globalAlpha = ja;
          ctx.fillStyle = rgba(jc, 1);
          ctx.fillText(JTEXT[popup.j], jsz * 0.06, 0);
          ctx.globalAlpha = ja * 0.45;
          ctx.fillStyle = '#ffffff';
          ctx.fillText(JTEXT[popup.j], jsz * 0.06, -jsz * 0.06);
          ctx.restore();
          spacing(0);
          if (popup.timing) {
            setFont('800', jsz * 0.34); spacing(jsz * 0.06);
            ctx.globalAlpha = ja;
            ctx.textAlign = 'center';
            ctx.fillStyle = popup.timing < 0 ? '#8fd0ff' : '#ff9ccc';
            ctx.fillText(popup.timing < 0 ? 'EARLY' : 'LATE', L.cx, jy + jsz * 0.78);
            spacing(0);
          }
          ctx.globalAlpha = 1;
        }
      }

      // 콤보 마일스톤 엣지 글로우
      var ee = (now - edge.t0) / 1.2;
      if (ee < 1) {
        ctx.globalCompositeOperation = 'lighter';
        ctx.globalAlpha = (1 - ee) * (1 - ee) * 0.9;
        ctx.drawImage(S.edge[edge.col].c, 0, 0, W, H);
        ctx.globalCompositeOperation = 'source-over';
        ctx.globalAlpha = 1;
      }

      // 리드인 READY
      if (v.state === 'playing' && t < 0 && t > -v.leadIn) {
        var ra = clamp((t + v.leadIn) / 0.3, 0, 1) * clamp(-t / 0.4, 0, 1);
        setFont('800', H * 0.06); spacing(H * 0.02);
        ctx.textAlign = 'center';
        ctx.globalAlpha = ra * 0.95;
        ctx.fillStyle = grad.prism;
        ctx.fillText('READY', L.cx + H * 0.01, H * 0.45);
        spacing(0);
        ctx.globalAlpha = 1;
      }

      // 클리어 배너
      if (bannerInfo.text) {
        var bt = now - bannerInfo.t0;
        var bk = easeOut(bt / 0.35);
        var bh = H * 0.13, by = H * 0.43;
        ctx.globalAlpha = bk * 0.85;
        var bgr = ctx.createLinearGradient(0, 0, W, 0);
        bgr.addColorStop(0, 'rgba(11,16,38,0)'); bgr.addColorStop(0.2, 'rgba(20,20,70,0.75)');
        bgr.addColorStop(0.8, 'rgba(20,20,70,0.75)'); bgr.addColorStop(1, 'rgba(11,16,38,0)');
        ctx.fillStyle = bgr;
        ctx.fillRect(0, by - bh / 2 * bk, W, bh * bk);
        ctx.globalAlpha = bk;
        ctx.fillStyle = 'rgba(238,243,255,0.35)';
        ctx.fillRect(W * 0.1, by - bh / 2 * bk, W * 0.8, 1);
        ctx.fillRect(W * 0.1, by + bh / 2 * bk - 1, W * 0.8, 1);
        var bsz = H * 0.07;
        setFont('900', bsz); spacing(bsz * 0.18 * (2 - bk));
        ctx.textAlign = 'center';
        ctx.fillStyle = bannerInfo.text === 'ALL PERFECT' ? grad.prism : bannerInfo.text === 'FULL COMBO' ? COL.cyan : COL.text;
        ctx.fillText(bannerInfo.text, L.cx + bsz * 0.09, by + 2);
        spacing(0);
        // 빛 스윕
        var sweep = ((bt * 0.8) % 1.6) / 1.2;
        if (sweep < 1) {
          ctx.globalCompositeOperation = 'lighter';
          drawSprite(S.soft.white, W * (0.15 + 0.7 * sweep), by, W * 0.12, bh * 0.9, 0.5 * bk);
          ctx.globalCompositeOperation = 'source-over';
        }
        ctx.globalAlpha = 1;
      }

      // 일시정지 / 카운트다운
      if (paused || v.state === 'paused') {
        ctx.fillStyle = 'rgba(5,7,20,0.6)';
        ctx.fillRect(0, 0, W, H);
      } else if (v.countdown > 0) {
        ctx.fillStyle = 'rgba(5,7,20,' + (0.45 * clamp(v.countdown / 3, 0, 1)).toFixed(3) + ')';
        ctx.fillRect(0, 0, W, H);
        var num = Math.ceil(v.countdown);
        var fr = num - v.countdown; // 0→1 within the second
        var ccol2 = num === 3 ? 'cyan' : num === 2 ? 'magenta' : 'lemon';
        var nsz = H * 0.2;
        ctx.globalCompositeOperation = 'lighter';
        var rr = H * (0.42 - 0.2 * easeOut(fr));
        drawSprite(S.bigRing[ccol2], L.cx, H * 0.45, rr * 2, rr * 2, 0.75 * (1 - fr));
        drawSprite(S.soft[ccol2], L.cx, H * 0.45, nsz * 2.4, nsz * 2.4, 0.5 * (1 - fr));
        ctx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.translate(L.cx, H * 0.45);
        var ns = 1.25 - 0.25 * easeOut(fr * 3);
        ctx.scale(ns, ns);
        setFont('900', nsz);
        ctx.textAlign = 'center';
        ctx.globalAlpha = fr < 0.8 ? 1 : (1 - fr) / 0.2;
        ctx.fillStyle = COL.text;
        ctx.fillText(String(num), 0, nsz * 0.04);
        ctx.restore();
        ctx.globalAlpha = 1;
      }
    }

    /* ---------------- public ---------------- */
    var api = {
      frame: frame,
      resize: resize,
      press: function (lane, kind) {
        if (lane < 0 || lane >= NL) return;
        beamCol[lane] = kind === 'flick' ? 'magenta' : 'cyan';
        beam[lane] = Math.max(beam[lane], 0.9);
      },
      judge: function (lane, j, type, timing, combo) {
        if (!W) return;
        var now = lastNow || performance.now() / 1000;
        var x = xAt(lane + 0.5, 0), y = L.judgeY;
        var col = JCOL[j] || 'white';
        popup.j = j; popup.timing = timing || 0; popup.t0 = now;
        if (j !== 'miss') {
          var big = j === 'perfect';
          spawnRing(x, y, L.laneW * (big ? 1.5 : 1.25), col, big ? 0.42 : 0.34);
          spawnParticles(x, y, col, j === 'perfect' ? 14 : j === 'great' ? 10 : 6, 520, true);
          laneFlash[lane] = j === 'perfect' ? 0.9 : 0.65;
          laneFlashCol[lane] = col;
          if (type === 'flick') {
            var p = pillars[pillarIdx]; pillarIdx = (pillarIdx + 1) % PILLARS;
            p.on = true; p.lane = lane; p.t0 = now;
            spawnParticles(x, y - L.noteH, 'magenta', 8, 700, true);
          }
          if (type === 'holdEnd') spawnRing(x, y, L.laneW * 1.9, 'mint', 0.5);
          if (combo > 0 && combo % 50 === 0) {
            edge.t0 = now;
            edge.col = MILESTONE_COLS[(combo / 50 - 1) % MILESTONE_COLS.length];
          }
        } else {
          laneFlash[lane] = 0.35; laneFlashCol[lane] = 'gray';
        }
      },
      lanePoint: function (lane) { // 판정선 위 레인 중심의 client 좌표 (테스트/포인터용)
        var rect = canvas.getBoundingClientRect();
        return { x: rect.left + xAt(lane + 0.5, 0), y: rect.top + L.judgeY - L.noteH };
      },
      banner: function (text) { bannerInfo.text = text; bannerInfo.t0 = lastNow || performance.now() / 1000; },
      setPaused: function (p) { paused = !!p; },
      laneAt: function (clientX, clientY) {
        if (!W) return -1;
        var rect = canvas.getBoundingClientRect();
        var x = clientX - rect.left, y = clientY - rect.top;
        var f = (y - L.vpY) / (L.judgeY - L.vpY);
        if (f <= 0.2 || y < H * 0.3) return -1;
        var lpos = ((x - L.cx) / f + L.Wn / 2) / L.laneW;
        if (lpos < -0.3 || lpos > NL + 0.3) return -1;
        return clamp(Math.floor(lpos), 0, NL - 1);
      },
      destroy: function () {
        alive = false;
        bgLayer = hwLayer = null; S = {};
      }
    };
    resize();
    return api;
  }

  PB.Render = { create: create };
})();
