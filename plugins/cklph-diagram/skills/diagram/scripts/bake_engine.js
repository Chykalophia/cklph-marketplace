/* Line-style bake engine. Runs once in headless Chrome, driven by bake.py.
 *
 * It reads the rendered diagram, decides what to draw for the requested line
 * style, and reports patches as JSON in a pre element (id cklph-bake-out). It never
 * edits the page: bake.py applies the patches to the source text, so the
 * deliverable carries plain SVG and no script.
 *
 * Shapes are classified by structure, not by class, because diagrams carry
 * their colours as inline attributes:
 *   connector  stroked line, polyline, or open path
 *   node       stroked rect, polygon, circle, ellipse, or closed path
 *   mark       filled shape with no stroke (bars, cells, dots, strips)
 * Skipped: text, anything in defs, the full-canvas paper, label plates
 * (paper-filled, unstroked), and anything under data-line="none" or
 * data-motion-decorative.
 *
 * Overlays reuse the source's own colour strings (a token or a palette hex),
 * never a computed value, so lint-a11y A2 still holds. Derived colours are
 * color-mix() of a source string, which adds no colour literal.
 */
(function () {
  "use strict";
  var CFG = window.__CKLPH_BAKE__ || {};
  var STYLE = CFG.line || "clean", FILLS = CFG.fills || "flat", SEED = CFG.seed || 1;
  var NS = "http://www.w3.org/2000/svg";
  var SHAPES = "rect,polygon,polyline,circle,ellipse,line,path";
  var HAND = { wobbly: 1, sketch: 1, crayon: 1 };

  function F(v) { return (Math.round(v * 10) / 10).toString(); }
  function rng(s) { s = (s % 2147483647) || 1; return function () { s = (s * 16807) % 2147483647; return s / 2147483647; }; }
  function noise(r, waves) {
    var w = waves.map(function (v) { return [v[0], v[1], r() * 6.283]; });
    return function (s) { var n = 0; for (var i = 0; i < w.length; i++) n += w[i][1] * Math.sin(s * 6.283 / w[i][0] + w[i][2]); return n; };
  }
  function esc(s) { return String(s).replace(/&/g, "&amp;").replace(/"/g, "&quot;").replace(/</g, "&lt;"); }

  /* colour helpers */
  function rgba(c) {
    var m = /rgba?\(([^)]+)\)/.exec(c || ""); if (!m) return null;
    var p = m[1].split(/[\s,\/]+/).filter(Boolean).map(parseFloat);
    return [p[0], p[1], p[2], p.length > 3 ? p[3] : 1];
  }
  function css(c) { return "rgb(" + Math.round(c[0]) + "," + Math.round(c[1]) + "," + Math.round(c[2]) + ")"; }
  function raw(e, prop) {
    /* read the style attribute's text: el.style would turn "#369" into rgb() and drop the author's token */
    var m = new RegExp("(?:^|;)\\s*" + prop + "\\s*:\\s*([^;!]+)", "i").exec(e.getAttribute("style") || ""), v = m && m[1].trim();
    if (v && v !== "none" && !/^url/i.test(v)) return v;
    v = e.getAttribute(prop); if (v && v !== "none" && !/^url/i.test(v)) return v.trim();
    for (var p = e.parentElement; p && p.tagName.toLowerCase() !== "svg"; p = p.parentElement) {
      v = p.getAttribute(prop); if (v && v !== "none" && !/^url/i.test(v)) return v.trim();
    }
    return null;
  }
  /* paint for an element's stroke ("s") or fill ("f"): the source string when there is one */
  function paint(i, w) {
    var r = w === "s" ? i.sRaw : i.fRaw, c = w === "s" ? i.st : i.fl;
    return r ? { v: r, op: 1 } : { v: css(c), op: c[3] };
  }
  function fillOf(i, w) { var p = paint(i, w); return "fill:" + p.v + (p.op < 1 ? ";fill-opacity:" + p.op.toFixed(2) : ""); }
  function strokeOf(i, w) { var p = paint(i, w); return "stroke:" + p.v + (p.op < 1 ? ";stroke-opacity:" + p.op.toFixed(2) : ""); }
  function shade(i, w, k) { var p = paint(i, w); return "color-mix(in srgb, " + p.v + " " + Math.round((1 - k) * 100) + "%, black)"; }
  function mix(c, k, to) { to = to || [0, 0, 0]; return [c[0] + (to[0] - c[0]) * k, c[1] + (to[1] - c[1]) * k, c[2] + (to[2] - c[2]) * k, 1]; }
  function same(a, b) { return a && b && Math.abs(a[0] - b[0]) + Math.abs(a[1] - b[1]) + Math.abs(a[2] - b[2]) < 6; }
  /* geometry */
  function rectPts(e) {
    var x = +e.getAttribute("x") || 0, y = +e.getAttribute("y") || 0, w = e.width.baseVal.value, h = e.height.baseVal.value;
    var r = parseFloat(getComputedStyle(e).rx) || +e.getAttribute("rx") || 0, P = [];
    r = Math.max(0, Math.min(r, w / 2, h / 2));
    function arc(cx, cy, a0) { for (var i = 1; i <= 8; i++) { var a = a0 + i * Math.PI / 16; P.push([cx + r * Math.cos(a), cy + r * Math.sin(a)]); } }
    P.push([x + r, y], [x + w - r, y]); if (r) arc(x + w - r, y + r, -Math.PI / 2);
    P.push([x + w, y + h - r]); if (r) arc(x + w - r, y + h - r, 0);
    P.push([x + r, y + h]); if (r) arc(x + r, y + h - r, Math.PI / 2);
    P.push([x, y + r]); if (r) arc(x + r, y + r, Math.PI);
    return P;
  }
  function ellPts(cx, cy, rx, ry) { var P = []; for (var j = 0; j < 36; j++) { var a = j * Math.PI / 18; P.push([cx + rx * Math.cos(a), cy + ry * Math.sin(a)]); } return P; }
  function shapes(e) {
    var t = e.tagName.toLowerCase();
    if (t === "rect") return [{ p: rectPts(e), c: true }];
    if (t === "circle") return [{ p: ellPts(e.cx.baseVal.value, e.cy.baseVal.value, e.r.baseVal.value, e.r.baseVal.value), c: true }];
    if (t === "ellipse") return [{ p: ellPts(e.cx.baseVal.value, e.cy.baseVal.value, e.rx.baseVal.value, e.ry.baseVal.value), c: true }];
    if (t === "line") return [{ p: [[e.x1.baseVal.value, e.y1.baseVal.value], [e.x2.baseVal.value, e.y2.baseVal.value]], c: false }];
    if (t === "polygon" || t === "polyline") {
      var P = []; for (var i = 0; i < e.points.numberOfItems; i++) { var q = e.points.getItem(i); P.push([q.x, q.y]); }
      return [{ p: P, c: t === "polygon" }];
    }
    if (t === "path") {
      /* Each subpath is sampled between its own start and end distance, read from a
       * prefix of d, so relative moves keep their pen position and a subpath shorter
       * than the sample step still lands on its endpoints. */
      var d = e.getAttribute("d") || "", cuts = [], m, re = /[Mm]/g;
      while ((m = re.exec(d))) if (m.index) cuts.push(m.index);
      cuts.push(d.length);
      var tmp = document.createElementNS("http://www.w3.org/2000/svg", "path"), out = [], s0 = 0, from = 0;
      (e.parentNode || e.ownerSVGElement).appendChild(tmp);
      try {
        cuts.forEach(function (cut) {
          var seg = d.slice(from, cut); from = cut;
          tmp.setAttribute("d", d.slice(0, cut));
          var s1 = tmp.getTotalLength(), len = s1 - s0, a = s0; s0 = s1;
          if (!(len > 1e-6)) return;
          /* At a shared distance the browser may answer with the neighbouring subpath's end. */
          var ep = Math.min(1e-3, len / 4), lo = a + ep, span = len - 2 * ep, n = Math.max(2, Math.ceil(len / 2)), Q = [];
          for (var i = 0; i <= n; i++) { var q = e.getPointAtLength(lo + span * i / n); Q.push([q.x, q.y]); }
          var c = /z/i.test(seg) && Math.hypot(Q[0][0] - Q[n][0], Q[0][1] - Q[n][1]) < 1;
          out.push({ p: c ? Q.slice(0, -1) : Q, c: c });
        });
      } finally { tmp.remove(); }
      return out;
    }
    return [];
  }
  function poly(P, c) {
    var Q = P.slice(), g = [], L = 0; if (c) Q.push(P[0]);
    for (var i = 0; i < Q.length - 1; i++) {
      var dx = Q[i + 1][0] - Q[i][0], dy = Q[i + 1][1] - Q[i][1], l = Math.hypot(dx, dy);
      if (l < 1e-6) continue; g.push({ x: Q[i][0], y: Q[i][1], dx: dx / l, dy: dy / l, s: L }); L += l;
    }
    return { g: g, L: L, c: c, P: P };
  }
  function at(pl, s) {
    s = pl.c ? ((s % pl.L) + pl.L) % pl.L : Math.max(0, Math.min(pl.L, s));
    var lo = 0, hi = pl.g.length - 1;
    while (lo < hi) { var m = (lo + hi + 1) >> 1; if (pl.g[m].s <= s) lo = m; else hi = m - 1; }
    var q = pl.g[lo], u = s - q.s; return { x: q.x + q.dx * u, y: q.y + q.dy * u, tx: q.dx, ty: q.dy };
  }
  function area(P) { var a = 0; for (var i = 0; i < P.length; i++) { var j = (i + 1) % P.length; a += P[i][0] * P[j][1] - P[j][0] * P[i][1]; } return a / 2; }
  function track(pl, step, over, nz, base, s0) {
    var end = pl.L + (pl.c ? over : 0), k = Math.max(2, Math.ceil(end / step)), out = []; s0 = s0 || 0;
    for (var i = 0; i <= k; i++) { var s = s0 + end * i / k, p = at(pl, s), o = (base || 0) + (nz ? nz(s) : 0); out.push([p.x - p.ty * o, p.y + p.tx * o]); }
    return out;
  }
  function toD(P, z) { return "M" + P.map(function (p) { return F(p[0]) + " " + F(p[1]); }).join(" L") + (z ? " Z" : ""); }
  function calli(pl, r, w0) {
    var end = pl.L, k = Math.max(2, Math.ceil(end / 2.5)), phi = -Math.PI / 4, nz = noise(r, [[80, .12], [23, .06]]), A = [], B = [];
    for (var i = 0; i <= k; i++) {
      var s = end * i / k, p = at(pl, pl.c ? s : Math.min(s, end - .01)), th = Math.atan2(p.ty, p.tx);
      var w = w0 * (.28 + 1.7 * Math.abs(Math.sin(th - phi))) * (1 + nz(s));
      if (!pl.c) w *= .25 + .75 * Math.min(1, s / 14, (end - s) / 14);
      A.push([p.x - p.ty * w / 2, p.y + p.tx * w / 2]); B.push([p.x + p.ty * w / 2, p.y - p.tx * w / 2]);
    }
    return pl.c ? toD(A, true) + " " + toD(B, true) : toD(A.concat(B.reverse()), true);
  }
  function hatchD(P, gap, ang, r, wob) {
    var co = Math.cos(ang), si = Math.sin(ang), R = P.map(function (p) { return [p[0] * co + p[1] * si, -p[0] * si + p[1] * co]; });
    var vmin = Infinity, vmax = -Infinity, d = "";
    R.forEach(function (q) { vmin = Math.min(vmin, q[1]); vmax = Math.max(vmax, q[1]); });
    function bk(u, w2) { return F(u * co - w2 * si) + " " + F(u * si + w2 * co); }
    for (var v = vmin + gap * (.3 + r() * .4); v < vmax; v += gap) {
      var xs = [];
      for (var i = 0; i < R.length; i++) { var a = R[i], b = R[(i + 1) % R.length]; if ((a[1] <= v) !== (b[1] <= v)) xs.push(a[0] + (v - a[1]) / (b[1] - a[1]) * (b[0] - a[0])); }
      xs.sort(function (m, n) { return m - n; });
      for (var j = 0; j + 1 < xs.length; j += 2) {
        var u1 = xs[j] + r() * 1.2, u2 = xs[j + 1] - r() * 1.2; if (u2 - u1 < 1) continue;
        d += "M" + bk(u1, v + (r() - .5) * wob) + " Q" + bk((u1 + u2) / 2, v + (r() - .5) * 2 * wob) + " " + bk(u2, v + (r() - .5) * wob) + " ";
      }
    }
    return d;
  }
  function sides(P, dx, dy) {
    var cw = area(P) > 0 ? 1 : -1, a = "", b = "";
    for (var i = 0; i < P.length; i++) {
      var p = P[i], q = P[(i + 1) % P.length], ex = q[0] - p[0], ey = q[1] - p[1], l = Math.hypot(ex, ey); if (l < 1e-6) continue;
      var nx = cw * ey / l, ny = -cw * ex / l; if (nx * dx + ny * dy <= 0) continue;
      var qd = "M" + F(p[0]) + " " + F(p[1]) + " L" + F(q[0]) + " " + F(q[1]) + " L" + F(q[0] + dx) + " " + F(q[1] + dy) + " L" + F(p[0] + dx) + " " + F(p[1] + dy) + " Z ";
      if (Math.abs(ny * dy) > Math.abs(nx * dx)) b += qd; else a += qd;
    }
    return [a, b];
  }
  function dashes(r) { var a = []; for (var i = 0; i < 14; i++) a.push((i % 2 ? .4 + r() * 1.4 : 3 + r() * 13).toFixed(1)); return a.join(" "); }
  function chevron(S) {
    var P = S[S.length - 1].p, T = P[P.length - 1], Q = null;
    for (var i = P.length - 2; i >= 0; i--) if (Math.hypot(T[0] - P[i][0], T[1] - P[i][1]) >= 3) { Q = P[i]; break; }
    if (!Q) return null;
    var l = Math.hypot(T[0] - Q[0], T[1] - Q[1]), dx = (T[0] - Q[0]) / l, dy = (T[1] - Q[1]) / l, bx = T[0] - dx * 9, by = T[1] - dy * 9;
    return { p: [[bx - dy * 4.5, by + dx * 4.5], T, [bx + dy * 4.5, by - dx * 4.5]], c: false };
  }

  /* classification */
  var svgs = [].slice.call(document.querySelectorAll("svg")).filter(function (s) { return !s.parentElement.closest("svg"); });
  var all = [].slice.call(document.querySelectorAll(SHAPES));
  var report = { line: STYLE, fills: FILLS, svgs: [], patches: [], counts: {} };

  function paperOf(svg) {
    var bg = [].slice.call(svg.querySelectorAll("rect")).find(function (r) { return r.getAttribute("width") === "100%"; });
    return bg ? rgba(getComputedStyle(bg).fill) : rgba(getComputedStyle(svg).backgroundColor) || [255, 255, 255, 1];
  }
  function accentOf(svg) {
    var m = svg.querySelector('marker[id*="accent"] polygon, marker[id*="accent"] path');
    return m ? rgba(getComputedStyle(m).fill) : null;
  }
  function classify(e, ctx) {
    if (e.closest("defs,marker,pattern,clipPath,mask,symbol,[data-line='none'],[data-motion-decorative]")) return null;
    var t = e.tagName.toLowerCase(), cs = getComputedStyle(e);
    if (t === "rect" && (e.getAttribute("width") === "100%" || e.getAttribute("height") === "100%")) return null;
    var st = rgba(cs.stroke), fl = rgba(cs.fill), sw = parseFloat(cs.strokeWidth) || 0;
    var stroked = st && st[3] * (+cs.strokeOpacity) > .05 && sw > 0;
    var fa = fl ? fl[3] * (+cs.fillOpacity) : 0, filled = fa > .04;
    var open = t === "line" || t === "polyline" || (t === "path" && !/z\s*$/i.test(e.getAttribute("d") || ""));
    var role = null;
    if (open && stroked) role = "connector";
    else if (!open && stroked) role = "node";
    else if (!open && filled && !same(fl, ctx.paper)) role = "mark";
    if (!role) return null;
    var accent = !!ctx.accent && (same(st, ctx.accent) || (!stroked && same(fl, ctx.accent))) || /accent/.test(cs.markerEnd || "");
    var bb = e.getBBox();
    if (role === "mark" && !(bb.width > 0 && bb.height > 0)) return null;
    return { e: e, t: t, cs: cs, role: role, st: st, fl: fl, fa: fa, sw: sw, accent: accent, bb: bb,
      sRaw: stroked ? raw(e, "stroke") : null, fRaw: filled ? raw(e, "fill") : null,
      marker: cs.markerEnd && cs.markerEnd !== "none" ? cs.markerEnd : "",
      dash: cs.strokeDasharray && cs.strokeDasharray !== "none" ? cs.strokeDasharray : "",
      cap: cs.strokeLinecap, thin: Math.min(bb.width, bb.height) < 8 };
  }

  /* patch builders: bake.py inserts markup before/after the element and adds attributes */
  var cur = null;
  function patch(info) { var i = all.indexOf(info.e); if (!cur || cur.i !== i) { cur = { i: i, before: "", after: "", attrs: [] }; report.patches.push(cur); } return cur; }
  function attr(info, a) { var p = patch(info); if (p.attrs.indexOf(a) < 0) p.attrs.push(a); }
  function carried(e) {
    var out = "";
    ["transform", "data-step", "data-motion-item"].forEach(function (a) { if (e.hasAttribute(a)) out += " " + a + '="' + esc(e.getAttribute(a)) + '"'; });
    return out;
  }
  function path(info, d, style, where, extra) {
    var s = '<path data-line-overlay="" d="' + d + '" style="' + esc(style) + '"' + carried(info.e) + (extra || "") + "/>";
    var p = patch(info); if (where === "before") p.before += s; else p.after += s;
    report.counts[STYLE] = (report.counts[STYLE] || 0) + 1;
  }
  function strokeStyle(info, extra) {
    var s = "fill:none;" + strokeOf(info, "s") + ";stroke-width:" + F(info.sw) + "px;stroke-linecap:round;stroke-linejoin:round";
    if (info.dash) s += ";stroke-dasharray:" + info.dash + ";stroke-linecap:" + info.cap;
    return s + (extra ? ";" + extra : "");
  }

  var PASSES = {
    wobbly: [{ waves: [[90, 1.3], [33, .55]], over: 6 }],
    sketch: [{ waves: [[70, 1.2], [26, .45]], base: .5, over: 10, w: .85 }, { waves: [[64, 1.3], [22, .5]], base: -.6, over: 13, w: .7, op: .7 }],
    crayon: [0, 1, 2].map(function (i) { return { waves: [[60, .7], [9, .3], [3.5, .25]], base: (i - 1) * .65, step: 2, over: 4, add: 1.3, op: .5 - i * .06, crayon: 1 }; })
  };
  function hand(info, r) {
    var S = shapes(info.e); if (info.role === "connector" && info.marker) { var ch = chevron(S); if (ch) S.push(ch); }
    S.forEach(function (sh) {
      var pl = poly(sh.p, sh.c); if (!pl.L) return;
      PASSES[STYLE].forEach(function (ps) {
        var pts = track(pl, ps.step || 4, ps.over || 0, noise(r, ps.waves), ps.base || 0, pl.c ? r() * pl.L : 0);
        var w = (info.sw * (ps.w || 1) + (ps.add || 0));
        /* a dash that carries meaning (planned, off-path, return) survives every hand style */
        var broken = ps.crayon && !info.dash ? ";stroke-linecap:butt;stroke-dasharray:" + dashes(r) : "";
        var extra = "stroke-width:" + F(w) + "px" + (ps.op ? ";opacity:" + ps.op : "") + broken;
        path(info, toD(pts, false), strokeStyle(info, extra));
      });
    });
    attr(info, "data-line-hidden");
  }
  function hatchMark(info, r, light) {
    var w = info.role === "mark" ? "f" : "s", a = light ? .18 : info.fa;
    var cfg = STYLE === "crayon" ? { gap: 2.3, gapA: 5, op: .42, hw: 2.6 } : STYLE === "sketch" ? { gap: 3.6, gapA: 7, op: .5, hw: .9 } : { gap: 3.2, gapA: 7, op: .55, hw: 1 };
    if (light) { cfg.gap += 1.4; cfg.op = .3; cfg.hw = Math.min(cfg.hw, 2); }
    var col = "fill:none;" + strokeOf(info, w) + ";stroke-linecap:round";
    if (info.thin && !light) {
      var b = info.bb;
      if (!(Math.max(b.width, b.height) > 0)) return;
      var L = b.width >= b.height ? [[b.x, b.y + b.height / 2], [b.x + b.width, b.y + b.height / 2]] : [[b.x + b.width / 2, b.y], [b.x + b.width / 2, b.y + b.height]];
      path(info, toD(track(poly(L, false), 3, 0, noise(r, [[40, .5], [9, .2]]), 0), false), col + ";stroke-width:" + F(Math.min(b.width, b.height) + .6) + "px;opacity:" + F(.6 + .4 * a));
    } else {
      shapes(info.e).forEach(function (sh) {
        if (!sh.c) return;
        var gap = cfg.gap + (1 - a) * cfg.gapA, op = cfg.op + (1 - cfg.op) * a, angs = STYLE === "sketch" && a > .55 ? [-.72, .78] : STYLE === "crayon" ? [-.72, -.5] : [-.72];
        angs.forEach(function (ang) {
          var d = hatchD(sh.p, gap, ang + (r() - .5) * .12, r, STYLE === "crayon" ? .6 : 1);
          if (d) path(info, d, col + ";stroke-width:" + cfg.hw + "px;opacity:" + F(op) + (STYLE === "crayon" ? ";stroke-dasharray:" + dashes(r) : ""));
        });
        if (!light) path(info, toD(track(poly(sh.p, true), 3, 4, noise(r, [[60, .8], [22, .35]]), 0, r() * 10), false), col + ";stroke-width:1px");
      });
    }
    attr(info, "data-line-unfilled");
  }
  function inset(info, off, style) {
    shapes(info.e).forEach(function (sh) {
      var pl = poly(sh.p, sh.c); if (!pl.L) return; var side = sh.c ? (area(sh.p) > 0 ? 1 : -1) : 1;
      path(info, toD(track(pl, 1.5, 0, null, off * side), sh.c), style);
    });
  }
  function extrude(info, dx, dy) {
    var useFill = info.role === "mark" || (info.fl && info.fa > .3 && info.fRaw);
    var w = useFill ? "f" : "s", a = useFill ? info.fa : info.st[3];
    var k = Math.max(.2, Math.min(1, Math.min(info.bb.width, info.bb.height) / (info.role === "mark" ? 24 : 40)));
    shapes(info.e).forEach(function (sh) {
      if (!sh.c) return; var ab = sides(sh.p, dx * k, dy * k);
      [[ab[0], .3], [ab[1], .52]].forEach(function (x) { if (x[0]) path(info, x[0], "fill:" + shade(info, w, x[1]) + ";stroke:" + shade(info, w, x[1]) + ";stroke-width:.75px" + (a < 1 ? ";opacity:" + a.toFixed(2) : ""), "before"); });
    });
  }
  /* Styles that replace a node's outline only take square rects: a rounded
   * corner is often a legend's shape cue (square = pipeline, round = buffer),
   * and a dashed outline means something the replacement would erase. */
  function rectOf(info) {
    if (info.t !== "rect") return null;
    var rx = parseFloat(getComputedStyle(info.e).rx) || +info.e.getAttribute("rx") || 0;
    if (rx > 6 || info.dash) return null;
    return { x: info.bb.x, y: info.bb.y, w: info.bb.width, h: info.bb.height };
  }

  var RUN = {
    clean: function () {},
    wobbly: function (i, r) { if (i.role === "mark") hatchMark(i, r); else { if (FILLS === "styled" && i.role === "node" && i.fa > .04) hatchMark(i, r, true); hand(i, r); } },
    calligraphy: function (i, r) {
      if (i.role === "mark") { attr(i, "data-line-soft"); if (!i.thin && Math.min(i.bb.width, i.bb.height) >= 10) shapes(i.e).forEach(function (sh) { if (sh.c) path(i, calli(poly(sh.p, true), r, i.sw * 1.1 || 1.6), fillOf(i, "f") + ";stroke:none"); }); return; }
      if (i.dash) return; /* a pen stroke cannot show dash gaps; the dashed original stays */
      var S = shapes(i.e); if (i.role === "connector" && i.marker) { var ch = chevron(S); if (ch) S.push(ch); }
      S.forEach(function (sh) { var pl = poly(sh.p, sh.c); if (pl.L) path(i, calli(pl, r, i.sw * 1.6), fillOf(i, "s") + ";fill-rule:evenodd;stroke:none"); });
      if (FILLS === "styled" && i.role === "node" && i.fa > .04) shapes(i.e).forEach(function (sh) { if (sh.c) [0, 1].forEach(function (k) { path(i, toD(track(poly(sh.p, true), 4, 0, noise(r, [[70, 1.6], [25, .8]]), -1 + k * 1.6, 0), true), fillOf(i, "s") + ";stroke:none;opacity:" + (k ? .10 : .15), "before"); }); });
      attr(i, "data-line-hidden");
    },
    double: function (i) {
      if (i.role === "mark") { if (!i.thin && Math.min(i.bb.width, i.bb.height) >= 14) inset(i, 3.5, "fill:none;" + strokeOf(i, "f") + ";stroke-width:.8px;stroke-dasharray:7 3 1.2 3"); return; }
      inset(i, 4.2, "fill:none;" + strokeOf(i, "s") + ";stroke-width:" + F(i.sw * .8) + "px;stroke-dasharray:7 3 1.2 3;stroke-linecap:round");
    },
    hairline: function (i) { if (i.role !== "mark") attr(i, "data-line-hair"); if (i.role === "node") attr(i, "data-line-soft-shadow"); },
    extrude: function (i) {
      if (i.role !== "connector") { extrude(i, 7, 8); return; }
      shapes(i.e).forEach(function (sh) {
        var pl = poly(sh.p, false);
        if (pl.L) path(i, toD(track(pl, 3, 0, null, 0).map(function (p) { return [p[0] + 2, p[1] + 3]; }), false), strokeStyle(i, "opacity:.35"), "before");
      });
    },
    glow: function (i) {
      if (i.role === "connector") shapes(i.e).forEach(function (sh) { var pl = poly(sh.p, sh.c); if (pl.L) path(i, toD(track(pl, 3, 0, null, 0), sh.c), "fill:none;" + strokeOf(i, "s") + ";stroke-width:" + F(i.sw + 6) + "px;opacity:.16;stroke-linecap:round", "before"); });
      else if (i.accent || i.role === "node") attr(i, i.accent ? "data-line-glow-strong" : "data-line-glow");
    },
    gradient: function (i) { if (i.role !== "mark") attr(i, "data-line-gradient"); },
    clay: function (i) { if (i.role === "node") attr(i, "data-line-clay"); },
    heirloom: function (i) {
      if (i.role === "node" && Math.min(i.bb.width, i.bb.height) >= 24) inset(i, 3, "fill:none;" + strokeOf(i, "s") + ";stroke-width:.6px");
      if (i.role === "connector" && i.marker) attr(i, i.accent ? "data-line-diamond-accent" : "data-line-diamond");
    },
    schematic: function (i, r, ctx) {
      if (i.role === "connector") { attr(i, "data-line-dim"); shapes(i.e).forEach(function (sh) { var pl = poly(sh.p, sh.c); if (pl.L > 24) path(i, toD(track(pl, 3, 0, null, 0), sh.c), "fill:none;stroke:" + (ctx.accentRaw || paint(i, "s").v) + ";stroke-width:" + F(i.sw + .75) + "px;stroke-dasharray:6 120;stroke-linecap:round;animation:cklph-packet 2.6s linear infinite;animation-delay:-" + F(r() * 2.6) + "s", "after", ' data-motion-decorative=""'); }); }
      if (i.role === "node" && i.accent) attr(i, "data-line-glow-strong");
    },
    boardroom: function (i) {
      if (i.role !== "connector" || i.t !== "path" || !/[CQSTA]/i.test(i.e.getAttribute("d") || "")) return;
      var S = shapes(i.e); if (S.length !== 1) return;
      var P = S[0].p, a = P[0], b = P[P.length - 1], k = Math.min(3, P.length - 1), tx = P[k][0] - a[0], ty = P[k][1] - a[1], o = "M" + F(a[0]) + " " + F(a[1]);
      o += Math.abs(tx) >= Math.abs(ty) ? " H" + F((a[0] + b[0]) / 2) + " V" + F(b[1]) + " H" + F(b[0]) : " V" + F((a[1] + b[1]) / 2) + " H" + F(b[0]) + " V" + F(b[1]);
      path(i, o, strokeStyle(i, ""), "after", i.marker ? ' marker-end="' + esc(i.marker) + '"' : "");
      attr(i, "data-line-hidden");
    },
    ledger: function (i) { if (i.role === "connector" && !i.dash) attr(i, "data-line-dots"); if (i.role === "node" && rectOf(i)) attr(i, "data-line-nostroke"); },
    enterprise: function (i) { if (i.role !== "mark") attr(i, "data-line-one"); var b = rectOf(i); if (i.role === "node" && i.accent && b) path(i, "M" + F(b.x) + " " + F(b.y) + " h4 v" + F(b.h) + " h-4 Z", fillOf(i, "s") + ";stroke:none"); },
    editorial: function (i, r, ctx) {
      var b = rectOf(i); if (i.role !== "node" || !b) return;
      attr(i, "data-line-nostroke");
      path(i, "M" + F(b.x) + " " + F(b.y + b.h) + " H" + F(b.x + b.w), "fill:none;" + strokeOf(i, "s") + ";stroke-width:" + (i.accent ? 2.5 : 1) + "px");
      if (i.accent && !ctx.annotated) {
        ctx.annotated = true; var cx = b.x + b.w / 2, cy = b.y + b.h / 2, rx = b.w / 2 + 12, ry = b.h / 2 + 11, P = [];
        for (var k = 0; k <= 52; k++) { var an = -.5 + k * (Math.PI * 2 + .35) / 52, j = 1 + (r() - .5) * .03; P.push([cx + rx * j * Math.cos(an), cy + ry * j * Math.sin(an)]); }
        path(i, toD(P, false), "fill:none;stroke:" + (ctx.inkRaw || css(ctx.ink)) + ";stroke-width:.75px");
      }
    },
    swiss: function (i) { var b = rectOf(i); if (i.role !== "node" || !b) return; attr(i, "data-line-nostroke"); path(i, "M" + F(b.x) + " " + F(b.y + 1.75) + " H" + F(b.x + b.w), "fill:none;" + strokeOf(i, "s") + ";stroke-width:3.5px"); },
    mission: function (i) {
      var b = rectOf(i); if (i.role !== "node" || !b) return; attr(i, "data-line-nostroke");
      var c = Math.min(10, b.w / 4, b.h / 3), x = b.x, y = b.y, W = b.w, H = b.h;
      path(i, "M" + F(x) + " " + F(y + c) + "V" + F(y) + "H" + F(x + c) + "M" + F(x + W - c) + " " + F(y) + "H" + F(x + W) + "V" + F(y + c) + "M" + F(x + W) + " " + F(y + H - c) + "V" + F(y + H) + "H" + F(x + W - c) + "M" + F(x + c) + " " + F(y + H) + "H" + F(x) + "V" + F(y + H - c), "fill:none;" + strokeOf(i, "s") + ";stroke-width:" + (i.accent ? 1.75 : 1.25) + "px;stroke-linecap:square");
    },
    botanical: function (i) {
      if (i.role === "connector") shapes(i.e).forEach(function (sh) { var pl = poly(sh.p, sh.c); if (pl.L) path(i, toD(track(pl, 3, 0, null, 0), sh.c), "fill:none;" + strokeOf(i, "s") + ";stroke-width:9px;opacity:.16;stroke-linecap:round", "before"); });
      if (i.role === "node" && !i.dash) attr(i, "data-line-nostroke");
    },
    glass: function (i) { if (i.role === "node") attr(i, "data-line-glass"); if (i.role === "connector") attr(i, "data-line-faint"); }
  };
  RUN.sketch = RUN.wobbly; RUN.crayon = RUN.wobbly; RUN.tilt = RUN.extrude;

  var run = RUN[STYLE];
  if (!run) { report.error = "unknown line style: " + STYLE; }
  else {
    var n = 0;
    svgs.forEach(function (svg, si) {
      var ctx = { paper: paperOf(svg), accent: accentOf(svg), annotated: false };
      var tx = svg.querySelector("text");
      ctx.ink = tx ? rgba(getComputedStyle(tx).fill) || [0, 0, 0, 1] : [0, 0, 0, 1];
      ctx.inkRaw = tx ? raw(tx, "fill") : null;
      function markerFill(sel) { var m = svg.querySelector(sel); return m ? raw(m, "fill") : null; }
      ctx.accentRaw = markerFill('marker[id*="accent"] polygon, marker[id*="accent"] path');
      var bg = [].slice.call(svg.querySelectorAll("rect")).find(function (r) { return r.getAttribute("width") === "100%"; });
      var info = { i: si, accent: ctx.accentRaw, ink: ctx.inkRaw, paper: bg ? raw(bg, "fill") : null,
        link: markerFill('marker[id*="link"] polygon, marker[id*="link"] path'),
        muted: markerFill('marker:not([id*="accent"]):not([id*="link"]) polygon, marker:not([id*="accent"]):not([id*="link"]) path') || ctx.inkRaw };
      report.svgs.push(info);
      [].slice.call(svg.querySelectorAll(SHAPES)).forEach(function (e) {
        n++;
        try {
          var c = classify(e, ctx); if (!c) return;
          if (HAND[STYLE] && c.role === "mark") RUN.wobbly(c, rng(SEED * 104729 + n));
          else run(c, rng(SEED * 7919 + n), ctx);
        } catch (err) {
          /* drop this element's partial patch and keep it as drawn */
          var idx = all.indexOf(e);
          report.patches = report.patches.filter(function (p) { return p.i !== idx; });
          if (cur && cur.i === idx) cur = null;
          (report.skipped = report.skipped || []).push({ i: idx, error: String(err && err.message || err) });
        }
      });
    });
    if (STYLE === "tilt") report.tilt = true;
    report.shapes = n;
    report.total = all.length;
  }
  var pre = document.createElement("pre"); pre.id = "cklph-bake-out"; pre.textContent = JSON.stringify(report);
  document.body.appendChild(pre);
})();
