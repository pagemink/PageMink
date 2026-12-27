import runs from "./landing-runs.js";
import { Engine, detect, formats } from "./engine.js";
import { startEffects } from "./landing-effects.js";
import { count } from "./count.js";

const $ = id => document.getElementById(id);
const still = { matches: !document.documentElement.classList.contains("moves") };
const names = { epub: "EPUB", azw3: "Kindle (AZW3)", mobi: "Older Kindle (MOBI)", docx: "Word (DOCX)", "kepub.epub": "Kobo (KEPUB)", md: "Markdown", htmlz: "Web page (HTMLZ)", txt: "Plain text" };
const order = ["azw3", "epub", "kepub.epub", "docx", "md", "txt", "htmlz", "mobi"];

startEffects(still);

let engine;
const getEngine = () => engine ??= new Engine();

/* Hero: pick a book, see its first page on the reader, convert it, save it. */
const input = $("file"), start = $("start"), panel = $("panel"), select = $("format"), go = $("convert"), save = $("download"), say = $("say");
let file, url, busy = false;

function reset() {
  save.hidden = true;
  go.hidden = false;
  if (url) URL.revokeObjectURL(url);
  url = undefined;
}

let opened = new AbortController(), readable = false;
async function open(next, sample = false) {
  if (!next) return;
  if (busy) {
    say.textContent = "Wait for this book to finish first.";
    return;
  }
  const from = detect(next.name);
  if (!from) {
    say.textContent = "PageMink can’t read " + next.name + ". Try an EPUB, Kindle, Word or Markdown file.";
    return;
  }
  // A new book replaces the last one, whatever that was still doing.
  opened.abort();
  const { signal } = opened = new AbortController();
  readable = false;
  file = next;
  reset();
  start.hidden = true;
  panel.hidden = false;
  $("book-name").textContent = next.name;
  select.replaceChildren(...order.filter(to => formats[from].includes(to)).map(to => new Option(names[to], to)));
  raise(select.value);
  select.disabled = false;
  go.disabled = true;
  go.textContent = "Convert";
  say.textContent = "Opening the book…";
  try {
    const info = await getEngine().inspect(next, { signal });
    if (file !== next) return;
    if (info.drm) {
      say.textContent = "This book is locked by the store it came from, so PageMink can’t open it.";
      return;
    }
    readable = true;
    go.disabled = false;
    say.textContent = "";
    if (sample) turnPage(info.title, "en", alice.map(node => node.cloneNode(true)));
    else await showPage(next, from, info, signal);
  } catch (error) {
    if (file === next) say.textContent = error.message;
  }
}

const alice = [...$("screen-page").children].map(node => node.cloneNode(true));
let page = 0;
/* The text runs on in columns, one screen wide each, so turning a page moves one column along. */
$("turn").addEventListener("click", () => {
  const text = $("screen-page"), step = $("screen").clientWidth;
  page = (page + 1) * step < text.scrollWidth - 2 ? page + 1 : 0;
  text.style.transform = `translateX(${-100 * page * step / text.clientWidth}%)`;
  flash();
});

/* The card for the chosen format stands up behind the reader. */
function raise(to) {
  for (const card of document.querySelectorAll("#fan li")) card.classList.toggle("is-up", card.dataset.to === to);
}

/** Puts the opening of the visitor's own book on the reader. The page is a bonus, so a failure here stays quiet. */
async function showPage(book, from, info, signal) {
  const title = info.title || book.name;
  turnPage(info.author || "", info.language, [Object.assign(document.createElement("p"), { className: "screen-title", textContent: title })]);
  try {
    let source = book;
    if (from === "txt") { /* already text */ }
    else {
      if (!formats[from].includes("txt")) {
        const { blob } = await getEngine().convert(book, { to: "epub", signal });
        source = new File([blob], "page.epub");
      }
      source = (await getEngine().convert(source, { to: "txt", signal })).blob;
    }
    if (file !== book) return;
    const blocks = (await source.slice(0, 400_000).text()).split(/\n\s*\n/).map(s => s.replace(/\s+/g, " ").trim()).filter(Boolean);
    // Skip Project Gutenberg's licence, the title page and the contents. The story starts where two long paragraphs sit close together.
    const licence = blocks.findIndex(s => s.includes("*** START OF"));
    if (licence >= 0) blocks.splice(0, licence + 1);
    // Mostly lower case, so a run of chapter names does not count as prose.
    const prose = s => s.length > 140 && !/^(contents|table of contents|produced by|\[?transcriber)/i.test(s) && (s.match(/\p{Lu}/gu)?.length ?? 0) < s.length * 0.08;
    let at = blocks.findIndex((s, i) => prose(s) && blocks.slice(i + 1, i + 4).some(prose));
    if (at < 0) at = blocks.findIndex(prose);
    if (at < 0) at = Math.min(blocks.length - 1, Math.floor(blocks.length / 10)); // Verse: open a little way in.
    const lines = blocks.slice(at, at + 60).map(text => Object.assign(document.createElement("p"), { textContent: text }));
    const before = blocks[at - 1];
    if (before && before.length < 70) lines.unshift(Object.assign(document.createElement("p"), { className: "screen-title", textContent: before }));
    turnPage(title, info.language, lines);
  } catch { /* The title below is already showing, and the conversion still works. */ }
}

function turnPage(title, lang, lines) {
  $("screen-book").textContent = title;
  $("screen-page").lang = lang || "";
  $("screen-page").replaceChildren(...lines);
  page = 0;
  $("screen-page").style.transform = "";
  flash();
}

function flash() {
  const screen = $("screen");
  screen.classList.remove("is-new");
  void screen.offsetWidth;
  screen.classList.add("is-new");
}

for (const button of document.querySelectorAll("[data-choose]")) button.addEventListener("click", () => input.click());
input.addEventListener("change", () => {
  const next = input.files[0];
  input.value = "";
  if (next) {
    scrollTo({ top: 0, behavior: still.matches ? "auto" : "smooth" });
    open(next);
  }
});
$("use-alice").addEventListener("click", async event => {
  const button = event.currentTarget;
  button.disabled = true;
  try {
    const response = await fetch("landing/alice.epub");
    if (!response.ok) throw new Error();
    open(new File([await response.blob()], "Alice in Wonderland.epub"), true);
    select.focus();
  } catch {
    say.textContent = "Couldn’t load Alice. Check your connection and try again.";
  } finally {
    button.disabled = false;
  }
});
select.addEventListener("change", () => { raise(select.value); reset(); if (!readable) return; go.disabled = false; say.textContent = ""; });

panel.addEventListener("submit", async event => {
  event.preventDefault();
  if (!file || busy || !readable) return;
  busy = true;
  go.disabled = select.disabled = true;
  go.textContent = "Converting…";
  say.textContent = "";
  try {
    const result = await getEngine().convert(file, { to: select.value });
    url = URL.createObjectURL(result.blob);
    save.href = url;
    save.download = result.name;
    go.hidden = true;
    save.hidden = false;
    save.focus();
    const ms = Math.max(1, Math.round(result.milliseconds));
    count("converted");
    say.textContent = "Converted in " + (ms < 1000 ? ms + " ms" : (ms / 1000).toFixed(1) + " seconds") + ". Your book stayed on this device.";
  } catch (error) {
    say.textContent = error.message;
  } finally {
    busy = false;
    go.disabled = select.disabled = false;
    go.textContent = "Convert";
  }
});

/* Drop a book anywhere on the page. */
{
  const zone = $("dropzone");
  let depth = 0;
  const hasFile = event => event.dataTransfer?.types?.includes("Files");
  addEventListener("dragenter", event => { if (hasFile(event)) { event.preventDefault(); depth++; zone.hidden = false; } });
  addEventListener("dragleave", event => { if (hasFile(event) && --depth <= 0) { depth = 0; zone.hidden = true; } });
  addEventListener("dragover", event => { if (hasFile(event)) event.preventDefault(); });
  addEventListener("drop", event => {
    if (!hasFile(event)) return;
    event.preventDefault();
    depth = 0;
    zone.hidden = true;
    scrollTo({ top: 0 });
    open(event.dataTransfer.files[0]);
  });
}

/* What each file type can become, read from the converter's own list. */
{
  const plain = { epub: "EPUB", azw3: "Kindle", docx: "Word", "kepub.epub": "Kobo", md: "Markdown", htmlz: "Web page", txt: "Plain text" };
  const colour = { epub: "epub", azw3: "kindle", docx: "word", kepub: "kobo", md: "md", html: "web", cbz: "kobo", fb2: "word", txt: "txt" };
  const show = ["azw3", "epub", "docx", "kepub.epub", "md", "htmlz", "txt"];
  const have = {
    epub: ["An EPUB", ".epub"], azw3: ["A Kindle book", ".azw3, .mobi, .azw and .prc"], docx: ["A Word document", ".docx"], kepub: ["A Kobo book", ".kepub and .kepub.epub"],
    md: ["A Markdown file", ".md and .markdown"], html: ["A web page", ".html, .htm, .xhtml and .htmlz"], cbz: ["A comic", ".cbz"], fb2: ["An FB2 book", ".fb2 and .fb2.zip"], txt: ["A plain text file", ".txt"],
  };
  const update = value => {
    $("become-lead").textContent = have[value][0] + " can become";
    $("become-list").replaceChildren(...show.filter(to => formats[value].includes(to)).map((to, i) => {
      const tile = Object.assign(document.createElement("li"), { textContent: plain[to], className: "t-" + to.split(".")[0] });
      tile.style.setProperty("--i", i);
      return tile;
    }));
    $("formats").style.setProperty("--have", `var(--c-${colour[value]})`);
    $("become-ext").textContent = "Opens " + have[value][1] + " files.";
  };
  $("have").addEventListener("change", event => update(event.target.value));
  update(document.querySelector("[name=have]:checked").value);
}

/* Loads the whole converter now, so it keeps working without a connection. */
$("ready").addEventListener("click", async event => {
  const button = event.currentTarget, note = $("ready-say");
  button.disabled = true;
  button.textContent = "Loading…";
  note.textContent = "";
  try {
    const response = await fetch("landing/alice.epub");
    await getEngine().inspect(new File([await response.blob()], "alice.epub"));
    button.textContent = "Converter loaded";
    document.dispatchEvent(new Event("pagemink:offline"));
    note.textContent = "Turn off your Wi-Fi, then drop a book anywhere on this page.";
  } catch {
    button.disabled = false;
    button.textContent = "Load the converter";
    note.textContent = "It didn’t load. Check your connection and try again.";
  }
});

/* The recorded run for each format. With motion, the command types itself and the books arrive one by one. */
let runTimer = 0;
function showRun(to) {
  const { lines, sum, time } = runs[to], part = (name, text) => Object.assign(document.createElement("span"), { className: name, textContent: text });
  const rows = lines.map(([title, end, info]) => {
    const row = part("line", "");
    row.append(part("ok", "ok"), "  ", part("src", `${title}.epub -> `), part("made", title + end), " ", part("info", info));
    return row;
  });
  rows.push(part("line sum", sum));
  $("lines").replaceChildren(...rows);
  $("tally").textContent = lines.length;
  $("tally-time").textContent = time;
  clearTimeout(runTimer);
  const commands = [...document.querySelectorAll(".run")];
  for (const command of commands) command.style.clipPath = "";
  if (still.matches) return;
  for (const row of rows) row.classList.add("is-off");
  $("tally").textContent = 0;
  let step = 0;
  const TYPED = 24;
  const next = () => {
    step++;
    if (step <= TYPED) for (const command of commands) command.style.clipPath = step < TYPED ? `inset(0 ${(100 - step / TYPED * 75).toFixed(1)}% 0 0)` : "";
    else {
      rows[step - TYPED - 1].classList.remove("is-off");
      $("tally").textContent = Math.min(step - TYPED, lines.length);
    }
    if (step < TYPED + rows.length) runTimer = setTimeout(next, step < TYPED ? 28 : 110);
  };
  runTimer = setTimeout(next, 150);
}
if (!still.matches) new IntersectionObserver(([entry], watcher) => {
  if (entry.isIntersecting) { watcher.disconnect(); showRun($("cli").dataset.to || "azw3"); }
}, { threshold: 0.4 }).observe($("result"));

/* The format for a whole folder: changes the command, the folder it fills and the books in flight. */
$("save").addEventListener("change", event => {
  const section = $("cli"), to = event.target.value, name = event.target.nextElementSibling.textContent;
  section.className = "cli t-" + to;
  section.dataset.to = to;
  for (const span of section.querySelectorAll(".to")) span.textContent = to;
  for (const span of section.querySelectorAll(".out")) span.textContent = name;
  const front = section.querySelector(".folder-out b");
  front.classList.remove("is-new");
  void front.offsetWidth;
  front.classList.add("is-new");
  section.dispatchEvent(new Event("pagemink:to"));
  showRun(to);
});

/* Computer tabs, with arrow keys. */
{
  const tabs = [...document.querySelectorAll('[role="tab"]')];
  const choose = (tab, focus) => {
    for (const t of tabs) {
      const on = t === tab;
      t.setAttribute("aria-selected", String(on));
      t.tabIndex = on ? 0 : -1;
      $(t.getAttribute("aria-controls")).hidden = !on;
    }
    if (focus) tab.focus();
  };
  if (/Windows/.test(navigator.userAgent)) choose($("t-win"));
  else if (/Linux/.test(navigator.userAgent) && !/Android/.test(navigator.userAgent)) choose($("t-linux"));
  tabs.forEach((tab, i) => {
    tab.addEventListener("click", () => choose(tab));
    tab.addEventListener("keydown", event => {
      const next = { ArrowRight: i + 1, ArrowLeft: i - 1, Home: 0, End: tabs.length - 1 }[event.key];
      if (next === undefined) return;
      event.preventDefault();
      choose(tabs[(next + tabs.length) % tabs.length], true);
    });
  });
  const copy = $("copy"), label = copy.textContent;
  let timer;
  copy.addEventListener("click", async () => {
    const commands = [...document.querySelectorAll(".code-page:not([hidden]) pre")].filter(pre => !pre.querySelector("a")).map(pre => pre.textContent).join("\n");
    try { await navigator.clipboard.writeText(commands); copy.textContent = "Copied"; } catch { copy.textContent = "Couldn’t copy. Select the text instead."; }
    clearTimeout(timer);
    timer = setTimeout(() => { copy.textContent = label; }, 1800);
  });
}

count("home");
