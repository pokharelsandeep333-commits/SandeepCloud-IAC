// Setup page: the scroll scenes, the device tabs, the copy buttons and the ad test.
// Everything here is extra: without it the page still shows every device's steps.
"use strict";

const wait = (ms) => new Promise((done) => setTimeout(done, ms));

function lean(el) {
  const goal = { x: 0, y: 0 };
  const at = { x: 0, y: 0 };
  let moving = false;
  const step = () => {
    at.x += (goal.x - at.x) * 0.09;
    at.y += (goal.y - at.y) * 0.09;
    el.style.setProperty("--mx", at.x.toFixed(4));
    el.style.setProperty("--my", at.y.toFixed(4));
    moving = Math.abs(goal.x - at.x) + Math.abs(goal.y - at.y) > 0.001;
    if (moving) requestAnimationFrame(step);
  };
  const aim = (x, y) => {
    goal.x = x;
    goal.y = y;
    if (!moving) requestAnimationFrame(step);
    moving = true;
  };
  el.addEventListener("pointermove", (event) => aim(event.clientX / innerWidth - 0.5, event.clientY / innerHeight - 0.5));
  el.addEventListener("pointerleave", () => aim(0, 0));
}

/* ---- Links to a section glide there. Browsers jump instead when the system's animations are off. From the keyboard they still jump ---- */
function startLinks() {
  let frame = 0;
  const stop = () => cancelAnimationFrame(frame);
  for (const type of ["wheel", "touchstart", "keydown", "pointerdown"]) addEventListener(type, stop, { passive: true });
  document.addEventListener("click", (event) => {
    const link = event.target.closest('a[href^="#"]');
    const target = link && document.getElementById(link.hash.slice(1));
    if (!target || event.defaultPrevented || !event.detail || event.button || event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    stop();
    history.pushState(null, "", link.hash);
    target.focus({ preventScroll: true });
    const from = scrollY;
    const goal = () => {
      const gap = parseFloat(getComputedStyle(target).scrollMarginTop) + (parseFloat(getComputedStyle(document.documentElement).scrollPaddingTop) || 0);
      const top = target.getBoundingClientRect().top + scrollY - gap;
      return Math.max(0, Math.min(top, document.documentElement.scrollHeight - innerHeight));
    };
    const time = Math.min(1100, 500 + Math.abs(goal() - from) / 8);
    let start;
    const step = (now) => {
      start ??= now;
      const t = Math.min(1, (now - start) / time);
      const eased = t < 0.5 ? 8 * t ** 4 : 1 - (2 - 2 * t) ** 4 / 2;
      scrollTo({ top: from + (goal() - from) * eased, behavior: "instant" });
      if (t < 1) frame = requestAnimationFrame(step);
    };
    frame = requestAnimationFrame(step);
  });
}

/* ---- Scroll scenes. scrollcraft.js pins the sections and publishes --sc-p ---- */
function startScroll() {
  const root = document.documentElement;
  root.classList.add("js");
  const nav = document.getElementById("nav");
  const pill = () => {
    const was = nav.classList.contains("pill");
    const now = scrollY > (was ? 8 : 90);
    if (was === now) return;
    nav.classList.toggle("pill", now);
    const from = now ? { opacity: 0, transform: "translateY(-4.5rem)" } : { opacity: 0 };
    nav.firstElementChild.animate([from, { opacity: 1, transform: "none" }], { duration: now ? 450 : 250, easing: "cubic-bezier(.23, 1, .32, 1)" });
  };
  addEventListener("scroll", pill, { passive: true });
  pill();

  // Cut each ad into the strips the ribs of the glass would show
  for (const ad of document.querySelectorAll(".ad")) {
    const card = ad.firstElementChild;
    ad.append(...Array.from({ length: 8 }, (_, i) => {
      const strip = document.createElement("div");
      strip.className = "strip";
      strip.style.setProperty("--i", i);
      strip.append(card.cloneNode(true));
      return strip;
    }));
    card.classList.add("ghost");
  }

  // The hero's phone and the pictures in the setup steps lean toward the pointer
  if (matchMedia("(hover: hover) and (pointer: fine)").matches) {
    for (const el of document.querySelectorAll(".hero, .setup")) lean(el);
  }

  if (!window.ScrollCraft) return;
  root.classList.add("acts");
  // These hide things until they are scrolled to, so they are only set when scripts run
  for (const el of document.querySelectorAll("[data-cue]")) el.setAttribute("data-sc-cue", el.dataset.cue);
  for (const el of document.querySelectorAll(".setup-head, .check-copy, .plate, .know h2, .know dl > div, .close-in > *")) el.setAttribute("data-sc-in", "");
  const engine = ScrollCraft.mount(document.body);
  // Section positions move when a device tab changes the page's height
  let height = document.body.scrollHeight;
  new ResizeObserver(() => {
    if (document.body.scrollHeight === height) return;
    height = document.body.scrollHeight;
    engine.layout();
  }).observe(document.body);
}

/* Keep the clock local and split the headline into strips that follow the scroll. */
function startHero() {
  const hero = document.querySelector(".hero");
  const clock = hero.querySelector(".status b");
  const keyword = hero.querySelector(".keyword");
  new ResizeObserver(([entry]) => {
    hero.style.setProperty("--hero-height", entry.target.offsetHeight + "px");
  }).observe(hero.querySelector(".hero-in"));
  let timer;
  const updateTime = () => {
    clearTimeout(timer);
    if (document.hidden) return;
    clock.textContent = new Date().toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" });
    timer = setTimeout(updateTime, 60000 - Date.now() % 60000 + 50);
  };
  updateTime();
  document.addEventListener("visibilitychange", updateTime);

  // The original text stays in the heading for assistive technology and text selection.
  for (let i = 0; i < 8; i++) {
    const slice = document.createElement("i");
    slice.setAttribute("aria-hidden", "true");
    slice.dataset.word = keyword.textContent;
    slice.style.setProperty("--i", i);
    slice.style.setProperty("--sign", i % 2 ? -1 : 1);
    keyword.append(slice);
  }
  keyword.dataset.word = keyword.textContent;
  keyword.classList.add("split");
}

/* Two fixed DNS-over-HTTPS checks. No dashboard access or visitor-supplied names. */
async function testLookup(name) {
  const bytes = [0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0];
  for (const label of name.split(".")) bytes.push(label.length, ...new TextEncoder().encode(label));
  const query = Uint8Array.from([...bytes, 0, 0, 1, 0, 1]);
  const started = performance.now();
  const response = await fetch("/dns-query", {
    method: "POST", headers: { Accept: "application/dns-message", "Content-Type": "application/dns-message" },
    body: query, credentials: "omit", referrerPolicy: "no-referrer", cache: "no-store", redirect: "error",
    signal: AbortSignal.timeout(5000),
  });
  if (!response.ok || response.headers.get("content-type")?.split(";")[0] !== "application/dns-message") return null;
  const answer = new Uint8Array(await response.arrayBuffer());
  const ms = Math.round(performance.now() - started);
  // Only count a successful answer to this exact question. The two probes expect a direct IPv4 record.
  const packet = new DataView(answer.buffer);
  const at = query.length;
  if (answer.length < at + 16 || packet.getUint16(0) !== 0 || (packet.getUint16(2) & 0xfa0f) !== 0x8000 ||
      packet.getUint16(4) !== 1 || !packet.getUint16(6) || !query.subarray(12).every((b, i) => b === answer[i + 12]) ||
      packet.getUint16(at) !== 0xc00c || packet.getUint16(at + 2) !== 1 || packet.getUint16(at + 4) !== 1 ||
      packet.getUint16(at + 10) !== 4) return null;
  return { blocked: packet.getUint32(at + 12) === 0, ms };
}

function startMetrics() {
  const field = (id) => document.getElementById(id);
  document.querySelector(".dns-summary").hidden = false;
  field("resolver").hidden = false;
  let replies = 0, requests = 0, blocked = 0, tests = 0;
  let last = 0, timer, pending = false;
  const refresh = async () => {
    clearTimeout(timer);
    if (document.hidden || pending) return;
    const remaining = last + 60000 - Date.now();
    if (remaining > 0) {
      timer = setTimeout(refresh, remaining);
      return;
    }
    pending = true;
    const [normal, ad] = await Promise.all(["example.com", "doubleclick.net"].map(name => testLookup(name).catch(() => null)));
    pending = false;
    last = Date.now();
    requests += 2;
    replies += Number(!!normal) + Number(!!ad);
    if (ad) {
      tests++;
      if (ad.blocked) blocked++;
    }
    const ok = normal && !normal.blocked;
    const timing = ok ? normal.ms + " ms" : "";
    document.documentElement.dataset.dns = ok ? "online" : "unknown";
    field("availability").textContent = ok ? "DNS online" : "DNS check failed";
    field("latency").textContent = timing;
    field("health").textContent = ok ? "Online" : "Unverified";
    field("roundtrip").textContent = timing || "No result";
    field("replies").textContent = replies + " / " + requests;
    field("filtered").textContent = ad ? blocked + " / " + tests : "No result";
    field("sample-time").textContent = "Checked " + new Date(last).toLocaleTimeString();
    if (!document.hidden) timer = setTimeout(refresh, 60000);
  };
  document.addEventListener("visibilitychange", refresh);
  requestAnimationFrame(() => requestAnimationFrame(refresh));
}

/* ---- Device tabs ---- */
function guessDevice() {
  const ua = navigator.userAgent;
  if (/iPhone|iPad|iPod/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1)) return "iphone";
  if (/Android/.test(ua)) return "android";
  if (/Macintosh/.test(ua)) return "mac";
  if (/Linux/.test(ua)) return "linux";
  return "windows";
}

function startTabs() {
  const list = document.getElementById("devices");
  const tabs = [...list.children];
  const panels = tabs.map((tab) => document.querySelector(tab.getAttribute("href")));
  list.setAttribute("role", "tablist");
  list.setAttribute("aria-label", "Your device");
  document.getElementById("setup").classList.add("tabbed");
  // The white pill behind the open tab. It slides to the next one
  const thumb = document.createElement("i");
  thumb.className = "thumb";
  thumb.setAttribute("aria-hidden", "true");
  list.prepend(thumb);
  let open = 0;
  const place = () => {
    list.style.setProperty("--x", `${tabs[open].offsetLeft}px`);
    list.style.setProperty("--w", `${tabs[open].offsetWidth}px`);
    list.style.setProperty("--y", `${tabs[open].offsetTop}px`);
    list.style.setProperty("--h", `${tabs[open].offsetHeight}px`);
  };
  new ResizeObserver(place).observe(list);
  // The old steps fade away on top while the new ones come in below, from the side the new tab is on
  let settle = () => {};
  const swap = (old, next, forward) => {
    settle();
    const { offsetTop: top, offsetLeft: left, offsetWidth: width, offsetHeight: height } = old;
    old.hidden = false;
    old.inert = true;
    old.classList.remove("enter");
    old.classList.add("leave");
    Object.assign(old.style, { top: `${top}px`, left: `${left}px`, width: `${width}px`, height: `${height}px` });
    next.hidden = false;
    next.classList.add("enter");
    for (const el of [list, old, next]) el.style.setProperty("--dir", forward ? 1 : -1);
    const timer = setTimeout(() => settle(), 240);
    settle = () => {
      clearTimeout(timer);
      old.classList.remove("leave");
      old.removeAttribute("style");
      old.inert = false;
      old.hidden = old !== panels[open];
      settle = () => {};
    };
  };
  let ready = false;
  const pick = (index, focus) => {
    const last = open;
    open = index;
    if (ready && index !== last) swap(panels[last], panels[index], index > last);
    tabs.forEach((tab, i) => {
      tab.setAttribute("aria-selected", String(i === index));
      tab.tabIndex = i === index ? 0 : -1;
      panels[i].hidden = i !== index && !panels[i].classList.contains("leave");
    });
    place();
    ready = true;
    if (focus) tabs[index].focus();
  };
  tabs.forEach((tab, i) => {
    tab.id = `tab-${panels[i].id}`;
    tab.setAttribute("role", "tab");
    tab.setAttribute("aria-controls", panels[i].id);
    panels[i].setAttribute("role", "tabpanel");
    panels[i].setAttribute("aria-labelledby", tab.id);
    tab.addEventListener("click", (event) => {
      event.preventDefault();
      pick(i);
    });
    tab.addEventListener("keydown", (event) => {
      const to = { ArrowRight: i + 1, ArrowLeft: i - 1, Home: 0, End: tabs.length - 1 }[event.key];
      const press = event.key === " ";
      if (to === undefined && !press) return;
      event.preventDefault();
      pick(press ? i : (to + tabs.length) % tabs.length, true);
    });
  });
  const fromHash = () => panels.findIndex((panel) => `#${panel.id}` === location.hash);
  const mine = panels.findIndex((panel) => panel.id === guessDevice());
  pick(fromHash() >= 0 ? fromHash() : mine);
  addEventListener("hashchange", () => { if (fromHash() >= 0) pick(fromHash()); });
  const label = { iphone: "iPhone or iPad", mac: "Mac", android: "Android", windows: "Windows PC", linux: "Linux computer" };
  for (const cta of document.querySelectorAll(".cta")) {
    const narrow = matchMedia("(max-width: 56em)");
    const hero = cta.closest(".hero");
    const fit = () => { cta.textContent = hero && narrow.matches ? "Set up DNS" : "Set up my " + label[panels[mine].id]; };
    if (hero) narrow.addEventListener("change", fit);
    fit();
    // The button names a device, so it opens that device's steps whatever tab was open
    cta.addEventListener("click", () => pick(mine));
  }
}

/* ---- Copy buttons ---- */
const SVG = "http://www.w3.org/2000/svg";
function icon(name) {
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("aria-hidden", "true");
  const use = document.createElementNS(SVG, "use");
  use.setAttribute("href", `/icons.svg#${name}`);
  svg.append(use);
  return svg;
}
function startCopy() {
  if (!navigator.clipboard) return;
  for (const box of document.querySelectorAll(".copy")) {
    const button = document.createElement("button");
    button.type = "button";
    button.setAttribute("aria-label", "Copy");
    button.append(icon("copy"));
    let reset;
    button.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(box.querySelector("code").textContent);
      } catch {
        const range = document.createRange();
        range.selectNodeContents(box.querySelector("code"));
        const selection = getSelection();
        selection.removeAllRanges();
        selection.addRange(range);
        button.setAttribute("aria-label", "Copy failed. Text selected for manual copying.");
        return;
      }
      button.replaceChildren(icon("check2"));
      button.setAttribute("aria-label", "Copied");
      clearTimeout(reset);
      reset = setTimeout(() => {
        button.replaceChildren(icon("copy"));
        button.setAttribute("aria-label", "Copy");
      }, 1800);
    });
    box.append(button);
  }
}

/* ---- The test: can this device reach an ad server? ---- */
const AD_FILE = "https://googleads.g.doubleclick.net/favicon.ico";
async function reaches(url, options) {
  try {
    await fetch(url, { cache: "no-store", signal: AbortSignal.timeout(6000), ...options });
    return true;
  } catch {
    return false;
  }
}

// A word seen through the ribs. Bent, each rib squeezes in a wider part of it; clear, they line up
function makePlate(plate) {
  const RIBS = 14;
  const words = Array.from({ length: RIBS }, (_, i) => {
    const rib = document.createElement("i");
    rib.style.clipPath = `inset(0 ${100 - ((i + 1) * 100) / RIBS}% 0 ${(i * 100) / RIBS}%)`;
    const word = document.createElement("span");
    word.style.setProperty("--i", i);
    word.style.transformOrigin = `${((i + 0.5) * 100) / RIBS}% 50%`;
    rib.append(word);
    plate.append(rib);
    return word;
  });
  return (text, state) => {
    plate.className = `plate sc-in ${state}`;
    for (const word of words) word.textContent = text;
  };
}

function startTest() {
  const write = makePlate(document.getElementById("verdict"));
  write("Blocked?", "bent");
  const button = document.getElementById("run");
  const words = document.getElementById("verdict-text");
  button.addEventListener("click", async () => {
    // Not "disabled": that would drop a keyboard user's place on the page
    if (button.getAttribute("aria-disabled") === "true") return;
    button.setAttribute("aria-disabled", "true");
    words.textContent = "Trying to load it\u2026";
    write("Checking", "bent busy");
    const [online, ad] = await Promise.all([
      reaches("/favicon.svg"),
      reaches(AD_FILE, { mode: "no-cors", credentials: "omit", referrerPolicy: "no-referrer" }),
      wait(1100),
    ]);
    if (!online) {
      words.textContent = "This page can\u2019t reach its own server, so the test says nothing. Check your connection and try again.";
      write("No answer", "bent");
    } else if (ad) {
      words.textContent = "The ad server answered. If you just changed your DNS settings, restart your browser. A VPN or your browser’s secure DNS setting may override them.";
      write("Ad arrived", "clear bad");
    } else {
      words.textContent = "The ad server didn’t answer. DNS filtering, a browser blocker or a connection issue can all cause this result.";
      write("Ad blocked", "clear good");
    }
    button.removeAttribute("aria-disabled");
    button.textContent = "Try again";
  });
}

/* ---- Setup section: the glass behind it, and the picture that fills itself in once it is on screen ---- */
function startSetup() {
  const section = document.getElementById("setup");
  const nav = document.getElementById("nav");
  const check = document.getElementById("check");
  // Follow the section in either direction. A small dead band prevents flicker
  // near the boundary. Never hide a link that has keyboard focus.
  const updateNav = () => {
    const line = innerHeight * 0.34;
    const slack = nav.inert ? 22 : 0;
    const inside = section.getBoundingClientRect().top < line + slack &&
      check.getBoundingClientRect().top > line - slack;
    const hide = inside && !nav.querySelector(":focus-visible");
    if (nav.inert !== hide) nav.inert = hide;
  };
  addEventListener("scroll", updateNav, { passive: true });
  addEventListener("resize", updateNav);
  nav.addEventListener("focusout", () => requestAnimationFrame(updateNav));
  new ResizeObserver(updateNav).observe(section);
  updateNav();

  const once = (rootMargin, els, run) => {
    const eye = new IntersectionObserver((entries) => {
      if (!entries.some((entry) => entry.isIntersecting)) return;
      eye.disconnect();
      run();
    }, { rootMargin });
    for (const el of els) eye.observe(el);
  };
  // Starting the glass takes a moment, so it happens in the quiet after the hero's entrance, or sooner if someone scrolls there first
  let glass = () => {
    glass = () => {};
    startGlass(document.getElementById("setup-glass"));
  };
  once("100%", [section], () => glass());
  setTimeout(() => (window.requestIdleCallback || setTimeout)(() => glass()), 3000);
  once("0px 0px -45%", section.querySelectorAll(".panel"), () => section.classList.add("live"));
  section.addEventListener("click", (event) => { if (event.target.closest(".devices")) section.classList.add("live"); });
}

startTabs();
startLinks();
startCopy();
startTest();
startScroll();
startSetup();
startHero();
startGlass(document.getElementById("glass"));
startPane(document.getElementById("how"), document.getElementById("scene"));

startMetrics();

// The page is ready: two frames later the hero's entrance starts (see hold.js)
requestAnimationFrame(() => requestAnimationFrame(() => document.documentElement.classList.remove("hold")));
