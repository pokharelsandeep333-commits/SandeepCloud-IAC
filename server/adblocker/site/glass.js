// The two pieces of fluted glass: the light moving behind the hero, and the pane
// that names are pushed through further down. Both are decoration: the page reads without them.
"use strict";

/* ---- Hero backdrop. The same small shader as sandeeppokharel.com.np ---- */
const VERT = "attribute vec2 p; void main() { gl_Position = vec4(p, 0.0, 1.0); }";
const FRAG = `
precision highp float;
uniform vec2 res;
uniform float time;
uniform float rib;
const vec3 base = vec3(0.902, 0.922, 0.949);
const vec3 lift = vec3(0.984, 0.988, 0.996);
const vec3 accent = vec3(0.655, 0.788, 0.953);

float blob(vec2 uv, vec2 c, float r) {
  vec2 d = uv - c;
  d.x *= res.x / res.y;
  return exp(-dot(d, d) / (r * r));
}
vec3 scene(vec2 uv) {
  float t = time;
  float a = blob(uv, vec2(0.72 + 0.08 * sin(t * 0.21), 0.58 + 0.10 * cos(t * 0.17)), 0.34);
  float b = blob(uv, vec2(0.30 + 0.10 * cos(t * 0.13), 0.30 + 0.08 * sin(t * 0.19)), 0.28);
  float c = blob(uv, vec2(0.52 + 0.14 * sin(t * 0.09 + 1.7), 0.86 + 0.05 * cos(t * 0.23)), 0.22);
  vec3 col = mix(base, lift, 0.55 + 0.45 * uv.y);
  col = mix(col, accent, clamp(a * 0.85, 0.0, 1.0));
  col = mix(col, mix(lift, accent, 0.45), clamp(b * 0.7, 0.0, 1.0));
  return mix(col, accent, clamp(c * 0.5, 0.0, 1.0));
}
void main() {
  vec2 uv = gl_FragCoord.xy / res;
  float f = fract(gl_FragCoord.x / rib);
  float curve = sin(f * 3.14159);
  vec3 col = scene(uv + vec2((f - 0.5) * -0.11, (f - 0.5) * 0.02));
  col += vec3(0.06) * pow(curve, 8.0);
  col -= vec3(0.05) * pow(1.0 - curve, 3.0);
  gl_FragColor = vec4(col, 1.0);
}`;

function startGlass(canvas) {
  const gl = canvas.getContext("webgl", { antialias: false, alpha: false });
  if (!gl) return;
  const program = gl.createProgram();
  for (const [type, source] of [[gl.VERTEX_SHADER, VERT], [gl.FRAGMENT_SHADER, FRAG]]) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    gl.attachShader(program, shader);
  }
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return;
  gl.useProgram(program);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  const at = gl.getAttribLocation(program, "p");
  gl.enableVertexAttribArray(at);
  gl.vertexAttribPointer(at, 2, gl.FLOAT, false, 0, 0);
  const uniform = (name) => gl.getUniformLocation(program, name);
  const [res, time, rib] = ["res", "time", "rib"].map(uniform);

  // Cap the soft background at a full HD pixel budget. Keep the ribs in CSS pixels.
  const size = () => {
    const w = Math.max(1, canvas.clientWidth);
    const h = Math.max(1, canvas.clientHeight);
    const scale = Math.min(1, Math.sqrt((1920 * 1080) / (w * h)));
    canvas.width = Math.round(w * scale);
    canvas.height = Math.round(h * scale);
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.uniform2f(res, canvas.width, canvas.height);
    gl.uniform1f(rib, (w < 700 ? 30 : 44) * canvas.width / w);
  };
  let frame = 0;
  let seen = true;
  let lastDraw = -Infinity;
  const draw = (now) => {
    frame = requestAnimationFrame(draw);
    // The backdrop moves slowly. Keep the phone and scroll rendering at native speed.
    if (now - lastDraw < 32) return;
    lastDraw = now;
    gl.uniform1f(time, now / 1000 + 12);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  };
  const run = () => {
    cancelAnimationFrame(frame);
    if (seen && !document.hidden && !gl.isContextLost()) frame = requestAnimationFrame(draw);
  };
  canvas.addEventListener("webglcontextlost", () => { cancelAnimationFrame(frame); canvas.classList.remove("on"); });
  new ResizeObserver(size).observe(canvas);
  new IntersectionObserver(([entry]) => { seen = entry.isIntersecting; run(); }).observe(canvas);
  document.addEventListener("visibilitychange", run);
  size();
  canvas.classList.add("on");
}

/* ---- The pane. Scrolling pushes names through it; names on the ad lists stay inside ---- */
const clamp = (v) => Math.min(1, Math.max(0, v));
const ease = (t) => (t < 0.5 ? 2 * t * t : 1 - (2 - 2 * t) ** 2 / 2);

function startPane(act, scene) {
  const canvas = scene.querySelector("canvas");
  const paneBox = scene.querySelector(".pane");
  const [laneIn, laneOut] = scene.querySelectorAll(".lane");
  const all = [...scene.querySelectorAll("#names li")].map((li) => ({
    name: li.firstChild.textContent.trim(),
    ad: li.classList.contains("ad-name"),
  }));
  const ctx = canvas.getContext("2d");
  const under = document.createElement("canvas"); // what lies behind the glass
  const back = under.getContext("2d");
  const LENS = 1.8; // how many rib widths each rib squeezes into itself
  const MARGIN = 80;
  let view, names, pane, ribs;

  function layout() {
    const box = scene.getBoundingClientRect();
    const p = paneBox.getBoundingClientRect();
    const dpr = Math.min(devicePixelRatio || 1, 2);
    const tall = p.width > box.width / 2; // CSS puts the pane across the scene when stacked
    view = { w: box.width, h: box.height, dpr, tall };
    pane = { x: p.left - box.left, y: p.top - box.top, w: p.width, h: p.height, r: parseFloat(getComputedStyle(paneBox).borderRadius) };
    canvas.width = Math.round(view.w * dpr);
    canvas.height = Math.round(view.h * dpr);
    under.width = Math.round((pane.w + MARGIN * 2) * dpr);
    under.height = Math.round(pane.h * dpr);
    const count = Math.max(6, Math.round(pane.w / (tall ? 30 : 40)));
    ribs = { count, w: pane.w / count };

    // Short screens fit fewer examples. Always show at least one passing and one blocked.
    const fontSize = tall ? Math.min(28, Math.max(18, view.w * 0.034)) : Math.min(34, view.w * 0.021);
    const space = tall ? pane.y - 34 : pane.h;
    const rows = Math.max(2, Math.min(tall ? 6 : 8, Math.floor(space / (fontSize * 1.3))));
    const px = Math.min(fontSize, Math.max(12, space / (rows * 1.3)));
    view.font = `500 ${px}px Geist, system-ui, sans-serif`;
    ctx.font = view.font;
    const left = parseFloat(getComputedStyle(scene).paddingLeft);
    names = all.slice(0, rows).map((item) => ({ ...item, width: ctx.measureText(item.name).width }));
    const widest = Math.max(...names.map((n) => n.width));
    const kept = names.filter((n) => !n.ad);
    if (tall) {
      const line = Math.min(px * 1.7, (pane.y - 34) / names.length);
      const lineOut = Math.min(px * 1.7, (view.h - pane.y - pane.h - 40) / kept.length);
      names.forEach((n, i) => {
        n.from = [left, 34 + line * (i + 0.5)];
        n.to = n.ad
          ? [left + (pane.w - n.width) * [0.2, 0.75, 0.4][(i - 1) / 2], pane.y + pane.h * [0.24, 0.5, 0.76][(i - 1) / 2]]
          : [left, pane.y + pane.h + 40 + lineOut * (kept.indexOf(n) + 0.5)];
        n.turn = (names.length - 1 - i) / names.length; // the lowest goes first
      });
      laneIn.style.left = laneOut.style.left = "";
      laneOut.style.top = `${pane.y + pane.h + 16}px`;
    } else {
      const line = pane.h / names.length;
      const right = view.w - left - widest;
      names.forEach((n, i) => {
        const y = pane.y + line * (i + 0.5);
        n.from = [left, y];
        n.to = [n.ad ? pane.x + pane.w / 2 - n.width / 2 : right, y];
        n.turn = [0.12, 0.5, 0.7, 0, 0.35, 0.82, 1, 0.24][i];
      });
      laneIn.style.left = `${left}px`;
      laneOut.style.left = `${right}px`;
      laneOut.style.top = "";
    }
  }

  function draw(p) {
    const { w, h, dpr } = view;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);
    back.setTransform(dpr, 0, 0, dpr, 0, 0);
    let caught = 0;
    const placed = names.map((n) => {
      const t = ease(clamp((p - 0.06 - n.turn * 0.46) / 0.36));
      if (n.ad) caught += t;
      return { n, t, x: n.from[0] + (n.to[0] - n.from[0]) * t, y: n.from[1] + (n.to[1] - n.from[1]) * t };
    });
    caught /= names.filter((n) => n.ad).length;

    // Behind the glass: light, and whatever name is passing
    const bw = pane.w + MARGIN * 2;
    back.fillStyle = "#f4f7fb";
    back.fillRect(0, 0, bw, pane.h);
    const glow = back.createRadialGradient(bw * 0.58, pane.h * 0.46, 0, bw * 0.58, pane.h * 0.46, Math.max(pane.w, pane.h) * 0.62);
    glow.addColorStop(0, `rgba(140, 186, 243, ${0.42 + 0.5 * caught})`);
    glow.addColorStop(1, "rgba(167, 201, 243, 0)");
    back.fillStyle = glow;
    back.fillRect(0, 0, bw, pane.h);

    for (const c of [ctx, back]) {
      c.font = view.font;
      c.textBaseline = "middle";
    }
    for (const { n, t, x, y } of placed) {
      ctx.fillStyle = "#0c0e12";
      ctx.fillText(n.name, x, y);
      back.fillStyle = n.ad ? `rgba(10, 86, 178, ${1 - 0.35 * t})` : "#0c0e12";
      back.fillText(n.name, x - pane.x + MARGIN, y - pane.y);
    }

    // The glass: each rib squeezes a wider slice of what is behind it
    ctx.save();
    ctx.beginPath();
    ctx.roundRect(pane.x, pane.y, pane.w, pane.h, pane.r);
    ctx.clip();
    const step = 1.5;
    for (let r = 0; r < ribs.count; r++) {
      const start = r * ribs.w;
      const middle = start + ribs.w / 2;
      for (let s = 0; s < ribs.w; s += step) {
        const x = start + s;
        const wide = Math.min(step, ribs.w - s);
        const from = Math.min(bw - wide * LENS, Math.max(0, MARGIN + middle + (x - middle) * LENS));
        ctx.drawImage(under, from * dpr, 0, wide * LENS * dpr, under.height, pane.x + x, pane.y, wide + 0.5, pane.h);
      }
      const shade = ctx.createLinearGradient(pane.x + start, 0, pane.x + start + ribs.w, 0);
      shade.addColorStop(0, "rgba(38, 78, 134, 0.20)");
      shade.addColorStop(0.16, "rgba(38, 78, 134, 0.03)");
      shade.addColorStop(0.42, "rgba(255, 255, 255, 0.50)");
      shade.addColorStop(0.72, "rgba(255, 255, 255, 0.04)");
      shade.addColorStop(1, "rgba(38, 78, 134, 0.15)");
      ctx.fillStyle = shade;
      ctx.fillRect(pane.x + start, pane.y, ribs.w + 0.5, pane.h);
    }
    ctx.restore();
  }

  // Follows the scroll a little behind the hand, and rests when there is nothing to do
  let now = 0;
  let frame = 0;
  const target = () => {
    const box = act.getBoundingClientRect();
    return clamp(-box.top / Math.max(1, box.height - innerHeight));
  };
  const tick = () => {
    const gap = target() - now;
    now = Math.abs(gap) < 0.0006 ? target() : now + gap * 0.18;
    draw(now);
    frame = gap === 0 || Math.abs(gap) < 0.0006 ? 0 : requestAnimationFrame(tick);
  };
  let seen = false;
  const wake = () => { if (seen && !document.hidden && !frame) frame = requestAnimationFrame(tick); };
  const again = () => { layout(); draw(now); wake(); };
  new IntersectionObserver(([entry]) => { seen = entry.isIntersecting; wake(); }, { rootMargin: "20%" }).observe(scene);
  document.addEventListener("visibilitychange", wake);
  addEventListener("scroll", wake, { passive: true });
  scene.classList.add("on");
  new ResizeObserver(again).observe(scene);
  document.fonts.load("500 16px Geist").then(again);
}
