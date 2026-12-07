/* Hermetic landing page. One small engine: the live grid (FLIP on transform), the shortcut picker, copy, Product Hunt badge. */
(() => {
  const reduce = matchMedia("(prefers-reduced-motion: reduce)");
  const EASE = "cubic-bezier(0.16, 1, 0.3, 1)";

  /* ---------- Product Hunt: paste the post id once the launch is scheduled ---------- */
  const PH_POST_ID = "";            // e.g. "1012345"
  const PH_SLUG = "hermetic";        // producthunt.com/posts/<slug>
  if (PH_POST_ID) {
    const url = `https://www.producthunt.com/posts/${PH_SLUG}?utm_source=badge-featured&utm_medium=badge&utm_campaign=badge-${PH_SLUG}`;
    document.getElementById("ph").innerHTML =
      `<a href="${url}"><img src="https://api.producthunt.com/widgets/embed-image/v1/featured.svg?post_id=${PH_POST_ID}&theme=light" alt="Hermetic on Product Hunt" width="250" height="54"></a>`;
  }

  /* touch screens tap, keyboards press */
  if (matchMedia("(hover: none)").matches) { const tr = document.querySelector(".demo__try"); if (tr) tr.textContent = "Try it: tap a key"; }

  /* ---------- The grid ---------- */
  const grid = document.getElementById("grid");
  const status = document.getElementById("status");
  const COLS = 8, ROWS = 2;
  const wins = new Map([...grid.querySelectorAll(".win")].map((el) => [el.dataset.id, el]));
  const BASE = ["chat", "web", "t1", "t2", "t3", "t4", "t5", "t6"];
  const L1 = { chat: [0,0,2,2], web: [2,0,3,2], t1: [5,0,1,1], t2: [5,1,1,1], t3: [6,0,1,1], t4: [6,1,1,1], t5: [7,0,1,1], t6: [7,1,1,1] };
  const L2 = { t1: [7,0,1,2], t2: [0,0,1,1], t3: [1,0,1,1], t4: [2,0,1,1], t5: [3,0,1,1], t6: [4,0,1,1] }; // README: front terminal in the last column, the rest across the top row
  const MESS = { chat: [0.4,0.1,2.6,1.6,-3], web: [1.8,0.35,3.4,1.5,2], t1: [4.6,0.05,1.7,1.1,4], t2: [5.3,0.8,1.6,1.1,-5],
                 t3: [3.9,0.9,1.5,1,3], t4: [6.2,0.2,1.6,1.2,-2], t5: [0.9,0.95,1.5,1,6], t6: [6.5,0.85,1.4,1.1,-4] };
  const WIDTHS = [4, 6, 8, 2]; // centre: half, wider, full, quarter, back
  const state = {}; // id -> {c,r,w,h,rot,gone}
  let focus = "web", extra = 0;

  const read = (el) => ({ c: +el.style.getPropertyValue("--c"), r: +el.style.getPropertyValue("--r"), w: +el.style.getPropertyValue("--w"), h: +el.style.getPropertyValue("--h") });
  wins.forEach((el, id) => (state[id] = { ...read(el), rot: 0, gone: false }));

  function render(next, opts = {}) {
    const first = new Map();
    wins.forEach((el, id) => first.set(id, el.getBoundingClientRect()));
    Object.entries(next).forEach(([id, s]) => {
      const el = wins.get(id); if (!el) return;
      Object.assign(state[id], s);
      const st = state[id];
      el.style.setProperty("--c", st.c); el.style.setProperty("--r", st.r);
      el.style.setProperty("--w", st.w); el.style.setProperty("--h", st.h);
      el.style.rotate = st.rot ? `${st.rot}deg` : "";
      el.classList.toggle("is-gone", !!st.gone);
    });
    wins.forEach((el, id) => el.classList.toggle("is-focus", id === focus && !state[id].gone));
    if (reduce.matches || opts.instant) return;
    let i = 0;
    wins.forEach((el, id) => {
      const a = first.get(id), b = el.getBoundingClientRect();
      if (!a.width || !b.width) return;
      const dx = a.left - b.left, dy = a.top - b.top, sx = a.width / b.width, sy = a.height / b.height;
      if (Math.abs(dx) < 1 && Math.abs(dy) < 1 && Math.abs(sx - 1) < 0.01 && Math.abs(sy - 1) < 0.01) return;
      const big = b.width * b.height > 40000;
      el.animate([{ transform: `translate(${dx}px, ${dy}px) scale(${sx}, ${sy})`, transformOrigin: "0 0" }, { transform: "none", transformOrigin: "0 0" }],
        { duration: big ? 420 : 300, easing: EASE, delay: (i++) * 28, fill: "backwards" });
    });
  }

  function say(keys, text) { status.innerHTML = `<kbd>${keys}</kbd> ${text}`; }
  const visible = () => [...wins.keys()].filter((id) => !state[id].gone);
  const full = (id, map) => { const [c, r, w, h] = map[id]; return { c, r, w, h, rot: 0, gone: false }; };

  function dropExtras(next) { wins.forEach((el, id) => { if (!BASE.includes(id)) next[id] = { gone: true }; }); }
  function removeGoneExtras() { wins.forEach((el, id) => { if (!BASE.includes(id) && state[id].gone) { el.remove(); wins.delete(id); delete state[id]; } }); extra = [...wins.keys()].length - BASE.length; }

  const acts = {
    layout1() { const n = {}; BASE.forEach((id) => (n[id] = full(id, L1))); dropExtras(n); focus = "web"; render(n); removeGoneExtras(); say("⌃⌥⌘ 1", "Chat, browser and terminals"); },
    layout2() { const n = {}; Object.keys(L2).forEach((id) => (n[id] = full(id, L2))); n.chat = { gone: true }; n.web = { gone: true }; dropExtras(n); focus = "t1"; render(n); removeGoneExtras(); say("⌃⌥⌘ 2", "Terminal grid"); },
    centre() {
      ensureFocusVisible();
      const s = state[focus], i = WIDTHS.indexOf(s.w), w = WIDTHS[(i + 1) % WIDTHS.length];
      render({ [focus]: { c: (COLS - w) / 2, r: 0, w, h: ROWS, rot: 0 } });
      say("⌃⌥⌘ Space", w === 8 ? "Full width" : w === 2 ? "A quarter, then back to half" : "Centred, a column wider each press");
    },
    left() { move(-1); }, right() { move(1); },
    new() {
      const cell = firstEmpty();
      if (!cell || extra >= 6) { say("⌃⌥⌘ N", "No empty cell. Press 1 to tidy up"); return; }
      const id = `n${Date.now()}`, el = document.createElement("div");
      el.className = "win win--term"; el.dataset.id = id; el.innerHTML = "<span>Term</span>";
      el.style.setProperty("--c", cell[0]); el.style.setProperty("--r", cell[1]); el.style.setProperty("--w", 1); el.style.setProperty("--h", 1);
      grid.appendChild(el); wins.set(id, el); state[id] = { c: cell[0], r: cell[1], w: 1, h: 1, rot: 0, gone: false }; extra++;
      focus = id; render({});
      if (!reduce.matches) el.animate([{ transform: "scale(0.4)", opacity: 0 }, { transform: "none", opacity: 1 }], { duration: 300, easing: EASE });
      say("⌃⌥⌘ N", "New window in the first empty cell");
    },
    mess() { const n = {}; BASE.forEach((id) => { const [c, r, w, h, rot] = MESS[id]; n[id] = { c, r, w, h, rot, gone: false }; }); dropExtras(n); render(n); removeGoneExtras(); say("Before", "Windows everywhere"); },
  };

  function ensureFocusVisible() { if (!state[focus] || state[focus].gone || state[focus].rot) { acts.layout1(); focus = "web"; } }
  function move(d) {
    ensureFocusVisible();
    const s = state[focus];
    let c = s.c + d, r = s.r;
    if (c < 0 || c + s.w > COLS) {
      if (s.h === 1) { r = d > 0 ? (r + 1) % ROWS : (r + ROWS - 1) % ROWS; c = d > 0 ? 0 : COLS - s.w; }
      else c = Math.max(0, Math.min(COLS - s.w, c));
    }
    const target = { c, r, w: s.w, h: s.h, rot: 0 };
    // swap with whatever sits there, like Hermetic keeps every cell filled once
    render({ [focus]: target });
    say(d < 0 ? "⌃⌥⌘ ←" : "⌃⌥⌘ →", d < 0 ? "One column left" : "One column right");
  }
  function firstEmpty() {
    const taken = Array.from({ length: ROWS }, () => Array(COLS).fill(false));
    visible().forEach((id) => { const s = state[id]; if (s.rot) return;
      for (let r = Math.floor(s.r); r < Math.ceil(s.r + s.h); r++) for (let c = Math.floor(s.c); c < Math.ceil(s.c + s.w); c++) if (taken[r]) taken[r][c] = true; });
    for (let c = 0; c < COLS; c++) for (let r = 0; r < ROWS; r++) if (!taken[r][c]) return [c, r];
    return null;
  }

  /* input: buttons always, keys while the hero is on screen */
  const caps = new Map([...document.querySelectorAll(".cap")].map((b) => [b.dataset.act, b]));
  let lastInput = 0;
  function run(act, fromKey) {
    lastInput = Date.now();
    const b = caps.get(act);
    if (fromKey && b) { b.classList.add("is-pressed"); setTimeout(() => b.classList.remove("is-pressed"), 140); }
    acts[act]();
  }
  caps.forEach((b, act) => b.addEventListener("click", () => run(act)));

  let heroOn = true;
  new IntersectionObserver(([e]) => { heroOn = e.isIntersecting; }, { threshold: 0.25 }).observe(grid);
  const KEYMAP = { Digit1: "layout1", Numpad1: "layout1", Digit2: "layout2", Numpad2: "layout2", ArrowLeft: "left", ArrowRight: "right", Space: "centre", KeyN: "new" };
  document.addEventListener("keydown", (e) => {
    const act = KEYMAP[e.code];
    if (!act || !heroOn || e.repeat) return;
    const t = e.target;
    if (t.closest && t.closest("input, textarea, select, [contenteditable], video")) return;
    const inDemo = t === grid || (t.closest && t.closest(".demo"));
    // arrows and space keep their scrolling job unless the grid has focus
    if ((act === "left" || act === "right" || act === "centre") && !inDemo) return;
    if (act === "centre" && t.closest && t.closest("button")) return; // space on a button clicks it
    e.preventDefault();
    run(act, true);
  });

  /* idle loop: a short show while nobody touches it, paused off screen and under reduced motion */
  const SHOW = ["mess", "layout1", "centre", "centre", "left", "layout2", "new", "new", "right", "layout1"];
  let step = 0;
  function tick() {
    const idle = Date.now() - lastInput > 8000;
    if (idle && heroOn && !reduce.matches && !document.hidden) { acts[SHOW[step]](); step = (step + 1) % SHOW.length; }
    setTimeout(tick, step === 1 ? 1400 : 2300);
  }
  setTimeout(tick, 1800);

  /* ---------- Shortcut picker ---------- */
  const shot = document.getElementById("shot"), cap = document.getElementById("shot-cap");
  const picks = [...document.querySelectorAll("#picker button")];
  picks.forEach((b) => b.addEventListener("click", () => {
    picks.forEach((p) => p.setAttribute("aria-pressed", p === b ? "true" : "false"));
    const g = b.dataset.g;
    shot.classList.add("is-loading");
    shot.poster = `media/clips/${g}.jpg`;
    shot.querySelector("source").src = `media/clips/${g}.mp4`;
    shot.setAttribute("aria-label", b.dataset.alt);
    shot.load();
    shot.addEventListener("loadeddata", () => shot.classList.remove("is-loading"), { once: true });
    playIfSeen();
    cap.innerHTML = `<strong>${b.lastChild.textContent.trim()}.</strong> ${b.dataset.d}`;
  }));

  /* the clip plays only while on screen, never under reduced motion */
  let shotOn = false;
  function playIfSeen() { if (shotOn && !reduce.matches) { shot.preload = "auto"; shot.play().catch(() => {}); } else shot.pause(); }
  new IntersectionObserver(([e]) => { shotOn = e.isIntersecting; playIfSeen(); }, { threshold: 0.3 }).observe(shot);
  shot.addEventListener("loadeddata", () => shot.classList.remove("is-loading"));

  /* each shortcut's result as a mini grid: [col, row, w, h, kind] kinds c chat, w browser, t terminal, g ghost (where it was) */
  const MINI = {
    "layouts": [[0,0,2,2,"c"],[2,0,3,2,"w"],[5,0,1,1,"t"],[5,1,1,1,"t"],[6,0,1,1,"t"],[6,1,1,1,"t"],[7,0,1,1,"t"],[7,1,1,1,"t"]],
    "move": [[2,0,2,2,"g"],[3,0,2,2,"w"]],
    "resize": [[2,0,2,1,"g"],[2,0,3,2,"w"]],
    "centre": [[2,0,4,2,"w"]],
    "new-window": [[0,0,1,1,"t"],[1,0,1,1,"t"],[0,1,1,1,"t"],[1,1,1,1,"t"]],
    "drag-to-swap": [[0,0,3,2,"w"],[3,0,2,2,"c"]],
    "terminal-grid": [[7,0,1,2,"t"],[0,0,1,1,"t"],[1,0,1,1,"t"],[2,0,1,1,"t"],[3,0,1,1,"t"],[4,0,1,1,"t"]],
    "save-layout": [[0,0,2,2,"c"],[2,0,3,2,"w"],[5,0,3,2,"t"]],
    "screenshot": [[2,0,3,2,"w"]],
    "record": [[0,0,2,2,"c"]],
  };
  picks.forEach((b) => {
    const m = document.createElement("span"); m.className = "mini"; m.setAttribute("aria-hidden", "true");
    m.innerHTML = (MINI[b.dataset.g] || []).map(([c, r, w, h, k]) => `<b class="${k}" style="grid-area:${r + 1}/${c + 1}/span ${h}/span ${w}"></b>`).join("");
    b.prepend(m);
  });

  /* tour: designed play control, native controls once playing */
  const tour = document.querySelector("#tour-video video"), play = document.querySelector("#tour-video .play");
  if (tour && play) {
    tour.removeAttribute("controls"); play.hidden = false;
    play.addEventListener("click", () => { play.hidden = true; tour.controls = true; tour.play().catch(() => {}); tour.focus(); });
  }

  /* ---------- Copy ---------- */
  const copy = document.getElementById("copy");
  copy.addEventListener("click", async () => {
    const label = copy.firstElementChild;
    try { await navigator.clipboard.writeText(document.querySelector(".sheet code").textContent); label.textContent = "Copied"; }
    catch { label.textContent = "Select and copy"; }
    setTimeout(() => (label.textContent = "Copy"), 1600);
  });
})();
