// Everything here is decoration or replay. The page and the converter work without it.
const $ = id => document.getElementById(id);
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
const ease = t => 1 - (1 - t) ** 3;
const smooth = t => t * t * (3 - 2 * t);

export function startEffects(still) {
  const loops = new Map();
  let paused = still.matches, frame = 0;

  /* One shared loop, and only for what is on the screen. */
  const tick = now => {
    frame = 0;
    for (const [element, loop] of loops) if (loop.seen) loop.draw(now / 1000, element);
    wake();
  };
  const wake = () => { if (!frame && !paused && [...loops.values()].some(l => l.seen)) frame = requestAnimationFrame(tick); };
  const watcher = new IntersectionObserver(entries => {
    for (const { target, isIntersecting } of entries) loops.get(target).seen = isIntersecting;
    wake();
  });
  const loop = (element, draw) => { loops.set(element, { draw, seen: false }); draw(0, element); watcher.observe(element); };

  const button = $("motion");
  if (still.matches) button.textContent = "Play motion";
  button.addEventListener("click", () => {
    if (still.matches) {
      // The system asks for less motion and the visitor wants it here, so start the page again with it on.
      try { localStorage.setItem("pagemink-motion", "on"); } catch { return; }
      return location.reload();
    }
    try { localStorage.removeItem("pagemink-motion"); } catch { /* Nothing was stored. */ }
    paused = !paused;
    button.setAttribute("aria-pressed", String(paused));
    button.textContent = paused ? "Play motion" : "Pause motion";
    cancelAnimationFrame(frame);
    frame = 0;
    wake();
  });

  headings(still);
  cards(still);
  race(still);
  footer(still);
  light(loop);
  signal(loop);
  move(loop);
  if (!still.matches) specimens(loop);
}

function headings(still) {
  if (still.matches) return;
  const seen = new IntersectionObserver(entries => {
    for (const { target, isIntersecting } of entries) if (isIntersecting) { target.classList.add("is-in"); seen.unobserve(target); }
  }, { threshold: 0.3 });
  for (const heading of document.querySelectorAll("main h2, .foot-line")) {
    const words = heading.textContent.trim().split(/\s+/);
    heading.replaceChildren(...words.flatMap((word, i) => {
      const outer = Object.assign(document.createElement("span"), { className: "w" });
      const inner = Object.assign(document.createElement("span"), { textContent: word });
      inner.style.setProperty("--i", i);
      outer.append(inner);
      return i ? [" ", outer] : [outer];
    }));
    heading.classList.add("rise");
    seen.observe(heading);
  }
  for (const drawing of document.querySelectorAll(".limits li")) seen.observe(drawing);
}

/* Scroll opens the cover, fans five cards out of the book, then sets them in a row. */
function cards(still) {
  const section = $("files"), row = $("cards"), cover = $("cover"), list = [...row.children];
  const wide = matchMedia("(min-width: 1024px) and (min-height: 680px)");
  let queued = false;
  const draw = () => {
    queued = false;
    if (!wide.matches || still.matches) { for (const card of list) card.style.transform = card.style.zIndex = ""; return; }
    const p = clamp(-section.getBoundingClientRect().top / (section.offsetHeight - innerHeight) * 1.12);
    const open = smooth(clamp(p / 0.3)), fan = smooth(clamp((p - 0.16) / 0.42)), set = smooth(clamp((p - 0.58) / 0.42));
    const middle = row.clientWidth / 2, spread = Math.min(225, row.clientWidth * 0.165);
    list.forEach((card, i) => {
      const away = i - 2, home = card.offsetLeft - row.offsetLeft + card.offsetWidth / 2 - middle;
      const x = away * spread * fan * (1 - set) + home * set - home;
      const y = away * away * 17 * fan * (1 - set), turn = away * 8 * fan * (1 - set);
      const size = 1 - 0.04 * (1 - fan);
      card.style.transform = `translate(${x.toFixed(1)}px, ${y.toFixed(1)}px) rotate(${turn.toFixed(2)}deg) scale(${size.toFixed(3)})`;
      card.style.zIndex = String(5 - Math.abs(away));
    });
    const first = list[2];
    cover.style.left = row.offsetLeft + first.offsetLeft - (first.offsetParent === row ? 0 : row.offsetLeft) + "px";
    cover.style.top = first.offsetTop + (first.offsetParent === row ? row.offsetTop : 0) + "px";
    cover.style.width = first.offsetWidth + "px";
    cover.style.height = first.offsetHeight + "px";
    cover.classList.toggle("is-back", open > 0.505);
    cover.style.zIndex = open < 0.5 ? "9" : "0";
    cover.style.transform = `perspective(1600px) rotateY(${(-178 * open).toFixed(1)}deg)`;
    cover.style.opacity = String(1 - smooth(clamp((p - 0.24) / 0.12)));
  };
  const queue = () => { if (!queued) { queued = true; requestAnimationFrame(draw); } };
  addEventListener("scroll", queue, { passive: true });
  addEventListener("resize", queue);
  document.fonts?.ready.then(queue);
  draw();
}

/* Replays the measured batch run in real time: each book lands at the app's average speed. */
function race(still) {
  const PM = 0.44, CAL = 45.2, BOOKS = 300, FALL = 0.22;
  const run = $("run"), label = run.textContent, css = getComputedStyle(document.documentElement);
  const colours = ["epub", "kindle", "word", "md", "txt", "kobo", "web"].map(n => css.getPropertyValue("--c-" + n).trim());
  const empty = css.getPropertyValue("--night-2").trim(), dark = css.getPropertyValue("--night").trim();
  // A fixed pattern, so both shelves hold the same 300 books.
  let seed = 7;
  const random = () => (seed = seed * 16807 % 2147483647) / 2147483647;
  const books = Array.from({ length: BOOKS }, () => ({ tall: 0.66 + random() * 0.34, thick: 0.7 + random() * 0.6, colour: colours[Math.floor(random() * 7)], band: random() }));
  const shelves = [[$("pm-shelf"), PM], [$("cal-shelf"), CAL]];

  const paint = (canvas, total, t) => {
    const scale = Math.min(devicePixelRatio || 1, 2), w = canvas.clientWidth, h = canvas.clientHeight;
    if (!w) return;
    if (canvas.width !== Math.round(w * scale) || canvas.height !== Math.round(h * scale)) { canvas.width = Math.round(w * scale); canvas.height = Math.round(h * scale); }
    const g = canvas.getContext("2d");
    g.setTransform(scale, 0, 0, scale, 0, 0);
    g.clearRect(0, 0, w, h);
    const rows = w < 640 ? 5 : 3, each = BOOKS / rows, step = h / rows, room = step - 12;
    for (let row = 0; row < rows; row++) {
      const shelf = books.slice(row * each, (row + 1) * each), unit = w / shelf.reduce((sum, b) => sum + b.thick, 0), floor = (row + 1) * step - 4;
      let x = 0;
      shelf.forEach((book, i) => {
        const width = book.thick * unit, tall = book.tall * room, age = t - (row * each + i + 1) / BOOKS * total + FALL * (t >= total ? 1 : 0);
        g.fillStyle = empty;
        g.fillRect(x + 0.75, floor - 5, width - 1.5, 5);
        if (age >= 0) {
          const drop = t === Infinity ? 1 : ease(clamp(age / FALL));
          g.globalAlpha = drop;
          g.fillStyle = book.colour;
          g.fillRect(x + 0.75, floor - tall - (1 - drop) * 26, width - 1.5, tall);
          if (book.band > 0.45) { g.fillStyle = dark; g.fillRect(x + 0.75, floor - tall * 0.84 - (1 - drop) * 26, width - 1.5, 3); }
          g.globalAlpha = 1;
        }
        x += width;
      });
      g.fillStyle = empty;
      g.fillRect(0, floor, w, 3);
    }
  };
  let frame = 0, last = Infinity;
  const draw = t => {
    last = t;
    for (const [canvas, total] of shelves) paint(canvas, total, t);
    $("pm-time").textContent = Math.min(t, PM).toFixed(2) + " s";
    $("cal-time").textContent = Math.min(t, CAL).toFixed(1) + " s";
  };
  const stop = () => { cancelAnimationFrame(frame); frame = 0; draw(Infinity); run.textContent = label; };
  const start = () => {
    const from = performance.now();
    run.textContent = "Skip to the end";
    draw(0);
    const tick = now => {
      const t = Math.max(0, now - from) / 1000;
      if (t >= CAL + FALL) return stop();
      draw(t);
      frame = requestAnimationFrame(tick);
    };
    frame = requestAnimationFrame(tick);
  };
  run.addEventListener("click", () => frame ? stop() : start());
  new ResizeObserver(() => draw(last)).observe(shelves[0][0]);
  if (still.matches || !("IntersectionObserver" in window)) return draw(Infinity);
  draw(0);
  const seen = new IntersectionObserver(([entry]) => { if (entry.isIntersecting) { seen.disconnect(); if (!frame) start(); } }, { threshold: 0.9 });
  seen.observe(shelves[0][0]);
}

/* The three sheets of the logo lift apart as the footer comes into view. */
function footer(still) {
  const foot = $("foot");
  if (still.matches) return;
  addEventListener("scroll", () => {
    const top = foot.getBoundingClientRect().top;
    if (top < innerHeight) foot.style.setProperty("--open", ease(clamp((innerHeight - top) / foot.offsetHeight)).toFixed(3));
  }, { passive: true });
}

/* Sun through moving leaves: mid grey leaves the photo alone, lighter warms it, darker shades it. */
function light(loop) {
  const canvas = $("light"), gl = canvas.getContext("webgl", { alpha: false, antialias: false, powerPreference: "low-power" });
  if (!gl) return canvas.remove();
  const shader = (type, source) => { const s = gl.createShader(type); gl.shaderSource(s, source); gl.compileShader(s); return s; };
  const program = gl.createProgram();
  gl.attachShader(program, shader(gl.VERTEX_SHADER, "attribute vec2 p; void main() { gl_Position = vec4(p, 0., 1.); }"));
  gl.attachShader(program, shader(gl.FRAGMENT_SHADER, `precision mediump float;
uniform vec2 size; uniform float time; uniform vec2 at;
float hash(vec2 p) { p = fract(p * vec2(123.34, 345.45)); p += dot(p, p + 34.345); return fract(p.x * p.y); }
float noise(vec2 p) { vec2 i = floor(p), f = fract(p); f = f * f * (3. - 2. * f);
  return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + 1.), f.x), f.y); }
void main() {
  vec2 p = gl_FragCoord.xy / size.y; p += at * .05;
  p = mat2(.82, -.57, .57, .82) * p; p.x *= 1.9;
  vec2 sway = vec2(sin(time * .55 + p.y * 2.), cos(time * .43 + p.x * 2.)) * .09;
  float leaves = noise(p * 3.1 + sway * 2.2) * .62 + noise(p * 7.3 - sway * 4. + 9.) * .38;
  float sun = smoothstep(.40, .60, leaves);
  gl_FragColor = vec4(mix(vec3(.20, .22, .34), vec3(.68, .62, .53), sun), 1.);
}`));
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return canvas.remove();
  gl.useProgram(program);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  gl.enableVertexAttribArray(0);
  gl.bindAttribLocation(program, 0, "p");
  gl.vertexAttribPointer(gl.getAttribLocation(program, "p"), 2, gl.FLOAT, false, 0, 0);
  const size = gl.getUniformLocation(program, "size"), time = gl.getUniformLocation(program, "time"), at = gl.getUniformLocation(program, "at");
  let x = 0, y = 0, toX = 0, toY = 0;
  addEventListener("pointermove", event => { toX = event.clientX / innerWidth - 0.5; toY = 0.5 - event.clientY / innerHeight; }, { passive: true });
  loop(canvas, now => {
    // Soft shadows need few pixels, so this runs at a third of the size.
    const w = Math.ceil(canvas.clientWidth / 3), h = Math.ceil(canvas.clientHeight / 3);
    if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; gl.viewport(0, 0, w, h); }
    x += (toX - x) * 0.05; y += (toY - y) * 0.05;
    gl.uniform2f(size, w, h); gl.uniform1f(time, now); gl.uniform2f(at, x, y);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  });
}

/* A wireless signal that goes flat once the converter no longer needs one. */
function signal(loop) {
  const canvas = $("signal"), css = getComputedStyle(document.documentElement);
  const colours = ["--c-epub", "--white", "--c-txt"].map(n => css.getPropertyValue(n).trim());
  let on = 1, goal = 1, draw, at = -1e4, pull = 0, toPull = 0;
  const box = canvas.parentElement;
  box.addEventListener("pointermove", event => { at = event.clientX; toPull = 1; }, { passive: true });
  box.addEventListener("pointerleave", () => { toPull = 0; });
  loop(canvas, draw = now => {
    on += (goal - on) * 0.045;
    pull += (toPull - pull) * 0.08;
    const scale = Math.min(devicePixelRatio || 1, 2), w = canvas.clientWidth, h = canvas.clientHeight;
    if (canvas.width !== Math.round(w * scale) || canvas.height !== Math.round(h * scale)) { canvas.width = Math.round(w * scale); canvas.height = Math.round(h * scale); }
    const g = canvas.getContext("2d");
    g.setTransform(scale, 0, 0, scale, 0, 0);
    g.clearRect(0, 0, w, h);
    g.lineWidth = 9;
    g.lineJoin = "round";
    colours.forEach((colour, n) => {
      g.strokeStyle = colour;
      g.beginPath();
      for (let x = 0; x <= w + 4; x += 4) {
        const swell = 0.35 + 0.65 * Math.sin(x / w * Math.PI) ** 2;
        g.lineTo(x, h - 172 + n * 22 + Math.sin(x / (62 + n * 23) - now * (2.1 - n * 0.35) + n) * 58 * swell * on * (1 + pull * 0.7 * Math.exp(-(((x - at) / 190) ** 2))));
      }
      g.stroke();
    });
  });
  document.addEventListener("pagemink:offline", () => {
    goal = 0;
    if (!document.documentElement.classList.contains("moves")) { on = 0; draw(0); }
  });
}

/* The two live samples: a weight running through the book's font, and a reading voice. */
function specimens(loop) {
  const split = element => {
    const spans = element.textContent.split(" ").map(word => Object.assign(document.createElement("span"), { textContent: word }));
    element.replaceChildren(...spans.flatMap((span, i) => i ? [" ", span] : [span]));
    return spans;
  };
  const each = (element, beat, rest) => {
    const spans = split(element);
    let shown = -1;
    loop(element, now => {
      const i = Math.floor(now / beat) % (spans.length + rest);
      if (i === shown) return;
      spans[shown]?.classList.remove("is-on");
      spans[i]?.classList.add("is-on");
      shown = i;
    });
  };
  each($("spec-font"), 0.7, 0);
  each($("spec-voice"), 0.36, 3);
}

/* Books of every kind leave one folder and land in the other as the format picked below. */
function move(loop) {
  const box = $("move"), section = $("cli"), kinds = ["epub", "docx", "md", "fb2", "txt", "kepub", "azw3"], FLIGHT = 4.2;
  const sheets = kinds.map(kind => {
    const sheet = Object.assign(document.createElement("i"), { className: "sheet" });
    box.append(sheet);
    return { sheet, kind, shown: "" };
  });
  const draw = now => {
    const target = section.dataset.to || "azw3", wide = box.clientWidth, high = box.clientHeight;
    const size = sheets[0].sheet.offsetWidth, tall = sheets[0].sheet.offsetHeight, folder = box.firstElementChild.offsetWidth;
    const from = (folder - size) / 2, to = wide - folder + from, floor = folder * 0.1, rise = high - tall - floor - 8;
    sheets.forEach((item, i) => {
      const p = (now / FLIGHT + i / sheets.length) % 1;
      const kind = p < 0.5 ? (item.kind === target ? "epub" : item.kind) : target;
      if (kind !== item.shown) { item.shown = kind; item.sheet.textContent = kind; item.sheet.className = "sheet t-" + kind; }
      const x = from + (to - from) * p, y = floor + rise * (1 - (2 * p - 1) ** 2) ** 0.8;
      // Each sheet turns over at the top, which is where its format changes.
      const turn = clamp(Math.abs(p - 0.5) / 0.07);
      item.sheet.style.transform = `translate(${x.toFixed(1)}px, ${(-y).toFixed(1)}px) rotate(${((p - 0.5) * 34).toFixed(1)}deg) scaleX(${Math.max(0.03, turn).toFixed(3)})`;
    });
  };
  let last = 0;
  loop(box, now => draw(last = now));
  new ResizeObserver(() => draw(last)).observe(box);
  section.addEventListener("pagemink:to", () => draw(last));
}
