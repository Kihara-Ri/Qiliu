// Run against a production build in a fresh browser context. No external traffic.
// Usage: node scripts/check-watch-ui.cjs <dist> [--engine=webkit] [--shots=<folder>]
const assert = require("node:assert/strict");
const path = require("node:path");
const playwright = require("playwright");
const flags = Object.fromEntries(process.argv.slice(2).filter(x => x.startsWith("--")).map(x => x.slice(2).split("=")));
const root = path.resolve(process.argv.slice(2).find(x => !x.startsWith("--")) || "dist");
const origin = "http://qiliu.test";

function mockDesktop() {
  window.requests = [];
  window.inspected = [];
  window.danmaku = { source: null, status: "connecting", lines: [] };
  const guest = { status: "guest", authenticated: false, userName: "", avatarUrl: "" };
  const channels = Array.from({ length: 200 }, (_, i) => ({ id: `Ch${i}.jp`, name: i ? `Channel ${i}` : "News",
    country: i % 2 ? "FR" : "JP", labels: [], languages: ["jpn"], categories: ["news"], aliases: [], logo: "", lineCount: 1 }));
  // Lightweight mock media playback so Chrome and WebKit can both exercise playing/paused/HUD states without external media.
  window.MediaSource = undefined;
  window.ManagedMediaSource = undefined;
  const proto = HTMLMediaElement.prototype;
  const origSrc = Object.getOwnPropertyDescriptor(proto, "src");
  const origPlay = proto.play;
  const origPause = proto.pause;
  const origLoad = proto.load;
  const origReady = Object.getOwnPropertyDescriptor(proto, "readyState");
  const origPaused = Object.getOwnPropertyDescriptor(proto, "paused");
  const origTime = Object.getOwnPropertyDescriptor(proto, "currentTime");
  const origBuf = Object.getOwnPropertyDescriptor(proto, "buffered");
  const mockState = new WeakMap();
  Object.defineProperty(proto, "src", {
    configurable: true,
    get() { return mockState.get(this)?.url ?? origSrc.get.call(this); },
    set(value) {
      if (typeof value === "string" && value.endsWith("/mock-live.mp4")) {
        const st = { url: value, paused: true, startedAt: Date.now(), elapsed: 0 };
        mockState.set(this, st);
        setTimeout(() => {
          if (mockState.get(this) !== st) return;
          this.dispatchEvent(new Event("loadedmetadata"));
          this.dispatchEvent(new Event("loadeddata"));
          this.dispatchEvent(new Event("canplay"));
        }, 20);
        return;
      }
      mockState.delete(this);
      origSrc.set.call(this, value);
    },
  });
  Object.defineProperty(proto, "readyState", {
    configurable: true,
    get() { return mockState.has(this) ? 4 : origReady.get.call(this); },
  });
  Object.defineProperty(proto, "paused", {
    configurable: true,
    get() { return mockState.has(this) ? mockState.get(this).paused : origPaused.get.call(this); },
  });
  Object.defineProperty(proto, "currentTime", {
    configurable: true,
    get() {
      const st = mockState.get(this);
      if (!st) return origTime.get.call(this);
      return st.paused ? st.elapsed : st.elapsed + (Date.now() - st.startedAt) / 1000;
    },
    set(v) {
      const st = mockState.get(this);
      if (st) { st.elapsed = Number(v) || 0; st.startedAt = Date.now(); }
      else origTime.set.call(this, v);
    },
  });
  Object.defineProperty(proto, "buffered", {
    configurable: true,
    get() {
      if (!mockState.has(this)) return origBuf.get.call(this);
      const t = this.currentTime;
      return { length: 1, start: () => 0, end: () => t + 2.5 };
    },
  });
  proto.play = function () {
    const st = mockState.get(this);
    if (!st) return origPlay.call(this);
    st.paused = false;
    st.startedAt = Date.now();
    this.dispatchEvent(new Event("playing"));
    return Promise.resolve();
  };
  proto.pause = function () {
    const st = mockState.get(this);
    if (!st) return origPause.call(this);
    st.elapsed = this.currentTime;
    st.paused = true;
    this.dispatchEvent(new Event("pause"));
  };
  proto.load = function () {
    if (mockState.has(this)) return;
    origLoad.call(this);
  };
  Object.defineProperty(HTMLVideoElement.prototype, "videoWidth", {
    configurable: true,
    get() { return mockState.has(this) ? 1280 : 0; },
  });
  window.__TAURI_INTERNALS__ = {
    metadata: { currentWindow: { label: "main" } },
    transformCallback: () => 1,
    async invoke(command, args) {
      if (command === "get_live_status") {
        if (args.source.startsWith("iptv:")) throw "IPTV 频道的直播状态以实际播放为准";
        return !args.source.includes("huya");
      }
      if (command === "get_bilibili_auth_status" || command === "logout_bilibili") return guest;
      if (command === "start_bilibili_qr_login") {
        return { imageDataUrl: "data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg'/>", expiresInSeconds: 180 };
      }
      if (command === "poll_bilibili_qr_login") {
        return { status: "authenticated", auth: { ...guest, authenticated: true, status: "authenticated", userName: "Test" } };
      }
      if (command === "get_iptv_catalog") return { fetchedAt: Date.now(), channels };
      if (command === "plugin:clipboard-manager|read_text") return window.clipboard ?? "";
      if (command === "start_danmaku") { window.danmaku.source = args.source; return null; }
      if (command === "stop_danmaku") { window.danmaku.source = null; return null; }
      if (command === "read_danmaku") return { status: window.danmaku.status, lines: window.danmaku.lines };
      if (command === "plugin:window|is_fullscreen") return Boolean(window.fullscreen);
      if (command === "plugin:window|set_fullscreen") {
        // As on macOS: going fullscreen forgets that the window was on top.
        window.fullscreen = args.value;
        if (args.value) window.onTop = false;
        return null;
      }
      if (command === "plugin:window|set_always_on_top") { window.onTop = args.value; return null; }
      if (command === "resolve_live_stream") {
        window.requests.push(args);
        if (args.source.endsWith("/9090")) {
          return {
            sourceUrl: args.source, platform: "bilibili", platformLabel: "Bilibili",
            title: "Live room", roomId: "9090", anchor: "Anchor 9090", avatarUrl: "", coverUrl: "",
            isLive: true, isReplay: false, url: `${location.origin}/mock-live.mp4`, format: "mp4",
            lineIndex: 0, lineCount: 1, lineName: "线路 1", lineOptions: [{ index: 0, label: "线路 1" }],
            qualityLabel: "原画", qualityOptions: [{ value: 10000, label: "原画" }],
            bitrate: 10000, startPositionSeconds: 0,
          };
        }
        if (args.source.endsWith("/Ch0.jp")) {
          return {
            sourceUrl: args.source, platform: "bilibili", platformLabel: "电视频道",
            title: "News Live", roomId: "Ch0.jp", anchor: "News", avatarUrl: "", coverUrl: "",
            isLive: true, isReplay: false, url: `${location.origin}/mock-live.mp4`, format: "mp4",
            lineIndex: args.lineIndex || 0, lineCount: 2, lineName: `线路 ${(args.lineIndex || 0) + 1}`,
            lineOptions: [{ index: 0, label: "线路 1" }, { index: 1, label: "线路 2" }],
            qualityLabel: args.bitrate === 400 ? "蓝光" : "原画",
            qualityOptions: [{ value: 10000, label: "原画" }, { value: 400, label: "蓝光" }],
            bitrate: args.bitrate || 10000, startPositionSeconds: 0,
          };
        }
        const room = args.source.split("/").pop();
        return { sourceUrl: args.source, platform: args.source.startsWith("iptv:") ? "iptv" : args.source.includes("huya") ? "huya" : "bilibili",
          title: `Title ${room}`, roomId: room, isLive: false, url: null, anchor: `Anchor ${room}`,
          platformLabel: "Test", qualityOptions: [], lineOptions: [], qualityLabel: "QN 400" };
      }
      return null;
    },
  };
}

/** Samples a transition from the real control: it needs intermediate frames, unless motion is reduced. */
async function motion(page, trigger, target, dimension, reduced) {
  const frames = await page.evaluate(async ({ trigger, target, dimension }) => {
    const box = document.querySelector(target);
    const read = () => box.getBoundingClientRect()[dimension];
    const values = [read()];
    document.querySelector(trigger).click();
    const start = performance.now();
    do {
      await new Promise(requestAnimationFrame);
      values.push(read());
    } while (performance.now() - start < 620);
    return values;
  }, { trigger, target, dimension });
  const a = frames[0], b = frames.at(-1);
  const mid = frames.find(x => x > Math.min(a, b) + 0.1 && x < Math.max(a, b) - 0.1);
  assert(Math.abs(a - b) > 1, `${trigger} did not move ${target}`);
  if (reduced) assert.equal(mid, undefined, `${trigger} moved gradually with reduced motion`);
  else assert.notEqual(mid, undefined, `${trigger} jumped`);
  return [a, b];
}

/** Every visible control must be the thing you hit at its own centre, and nothing may be cut off sideways. */
async function reachable(page, where, scope = "body") {
  const covered = await page.evaluate((scope) => [...document.querySelectorAll(`${scope} button, ${scope} input, ${scope} select, ${scope} summary`)].filter(node => {
    const style = getComputedStyle(node);
    const box = node.getBoundingClientRect();
    if (!box.width || style.visibility === "hidden" || node.closest("[inert]") || !node.checkVisibility({ contentVisibilityAuto: true })) return false;
    const list = node.closest(".panel-list, .settings-scroll, .lobby")?.getBoundingClientRect();
    const x = box.left + box.width / 2, y = box.top + box.height / 2;
    if (list && (y < list.top || y >= list.bottom)) return false;
    if (box.left < 0 || box.right > innerWidth + 0.5 || y < 0 || y > innerHeight) return true;
    const hit = document.elementFromPoint(x, y);
    return !hit || !(node === hit || node.contains(hit) || hit.closest("label")?.contains(node) || hit.closest(".panel-notice"));
  }).map(node => {
    const box = node.getBoundingClientRect();
    const hit = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2);
    return `${node.id || node.className}:${node.textContent.trim().slice(0, 16)} at ${box.top}+${box.height} hits ${hit?.id || hit?.className}`;
  }), scope);
  assert.deepEqual(covered, [], `covered controls: ${where}`);
}

/** Danmaku stays out of sight until asked for, and keeping the window on top is one press. */
async function checkDanmaku(page, { has, settle, shot, touch, height }) {
  const shown = () => page.isVisible("#danmaku-panel");
  const said = (id, count, ageSeconds) => ({ id, text: `第 ${id} 句弹幕，内容稍微长一点`, count, ageSeconds });
  assert.equal(await page.isVisible("#danmaku-toggle"), false, "a television channel has no danmaku");
  await page.keyboard.press("Control+l");
  await page.fill("#panel-search", "https://live.bilibili.com/9090");
  await page.click(".link-card .is-primary");
  await page.waitForFunction(() => window.danmaku.source === "https://live.bilibili.com/9090");
  if (await has("settings-open")) await page.click("#list-trigger");
  await settle();
  assert.equal(await shown(), false, "danmaku never opens by itself");
  await reachable(page, "danmaku toggle");
  await shot("danmaku-closed");

  await page.click("#danmaku-toggle");
  await page.waitForSelector(".danmaku-empty");
  assert.match(await page.textContent("#danmaku-list"), /正在连接/);
  await page.evaluate(lines => { window.danmaku.status = "connected"; window.danmaku.lines = lines; },
    [...Array.from({ length: 24 }, (_, i) => said(i, 1, 150 - i * 4)), said(24, 48, 5)]);
  await page.waitForFunction(() => document.querySelectorAll(".danmaku-line").length === 25);
  assert.deepEqual(await page.locator(".danmaku-time").allTextContents(), ["2 分钟前", "1 分钟前", "刚刚"]);
  assert.equal(await page.locator(".danmaku-line b:visible").allTextContents().then(String), "×48");
  await settle();
  await reachable(page, "danmaku open");
  await shot("danmaku");

  // Reading further up is never interrupted.
  await page.evaluate(() => { document.getElementById("danmaku-list").scrollTop = 0; });
  await page.evaluate(line => { window.danmaku.lines.push(line); }, said(25, 1, 0));
  await page.waitForSelector("#danmaku-latest:not([hidden])");
  assert.equal(await page.evaluate(() => document.getElementById("danmaku-list").scrollTop), 0);
  await page.click("#danmaku-latest");
  await page.waitForFunction(() => document.querySelectorAll(".danmaku-line").length === 26);

  await page.click("#live-video", { position: { x: 40, y: height / 2 } });
  await settle();
  assert.equal(await shown(), true, "the floating window stays while the picture is used");
  await page.click("#danmaku-close");
  await settle();
  assert.equal(await shown(), false);
  if (!touch) {
    await page.keyboard.press("c");
    await settle();
    assert.equal(await shown(), true);
    await page.keyboard.press("Escape");
    await settle();
    assert.equal(await shown(), false);
  }
  await page.mouse.move(60, height / 2);
  await page.click("#danmaku-toggle");
  await page.click("#list-trigger");
  await settle();
  assert.equal(await shown(), false, "the channel panel takes its place");
  await page.click("#list-trigger");
  await settle();

  await page.click("#on-top-toggle");
  await page.waitForSelector('#on-top-toggle[aria-pressed="true"]');
  assert.equal(await page.evaluate(() => window.onTop), true);
  await shot("on-top");
  // Chromium focuses a clicked button and shortcuts then belong to it; the app's WebKit does not.
  await page.evaluate(() => document.activeElement?.blur());
  await page.keyboard.press("f");
  await page.waitForFunction(() => window.fullscreen);
  await page.waitForTimeout(1100);
  assert.equal(await page.evaluate(() => window.onTop), false, "a fullscreen window needs no pinning");
  await page.keyboard.press("f");
  await page.waitForFunction(() => !window.fullscreen && window.onTop, null, { timeout: 3000 });
  await page.keyboard.press("t");
  await page.waitForSelector('#on-top-toggle[aria-pressed="false"]', { state: "attached" });
  assert.equal(await page.evaluate(() => window.onTop), false);

  await page.click("#settings-trigger");
  await settle();
  await page.click("#danmaku-enabled");
  assert.equal(await page.evaluate(() => window.danmaku.source), null, "switching it off stops receiving");
  await shot("danmaku-setting");
  await page.click("#close-preferences");
  await settle();
  assert.equal(await page.isVisible("#danmaku-toggle"), false);
}

async function check(browser, width, height, options = {}) {
  const { reduced = false, touch = false, windows = false } = options;
  const label = [`${width}x${height}`, reduced && "reduced", touch && "touch", windows && "windows"].filter(Boolean).join(" ");
  const context = await browser.newContext({
    viewport: { width, height }, reducedMotion: reduced ? "reduce" : "no-preference", hasTouch: touch,
    ...(touch && flags.engine !== "webkit" ? { isMobile: true } : {}),
    ...(windows ? { userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/140 Safari/537.36" } : {}),
  });
  const page = await context.newPage();
  page.setDefaultTimeout(4500);
  const errors = [];
  page.on("pageerror", e => { errors.push(e.message); console.error(label, e.message); });
  await page.route("**/*", route => {
    const url = new URL(route.request().url());
    if (url.origin !== origin) return route.abort();
    if (url.pathname === "/mock-live.mp4") return route.fulfill({ status: 200, contentType: "video/mp4", body: Buffer.alloc(0) });
    return route.fulfill({ path: path.join(root, url.pathname === "/" ? "index.html" : url.pathname) });
  });
  await page.addInitScript(mockDesktop);
  const shot = name => flags.shots && page.screenshot({ path: path.join(flags.shots, `${label.replaceAll(" ", "-")}-${name}.png`) });
  const settle = (ms = 480) => page.waitForTimeout(ms);
  const has = name => page.evaluate(name => document.getElementById("app").classList.contains(name), name);
  const names = list => page.locator(`${list} .row-name`).allTextContents();
  const focused = () => page.evaluate(() => document.activeElement?.id || document.activeElement?.className);
  const small = width <= 760 || height <= 540;
  const reopen = async () => { if (!await has("settings-open")) await page.click("#list-trigger"); await settle(); };
  try {
    // First launch: stays on the home lobby without auto-opening the panel.
    await page.goto(origin);
    await page.waitForSelector("#lobby:not([hidden])");
    await page.waitForSelector("#lobby-list .source-row");
    await settle();
    assert.equal(await has("settings-open"), false, "first launch shows lobby instead of panel");
    assert.equal(await page.isVisible("#hud"), false, "idle hides HUD");
    await reachable(page, "first launch lobby");
    await shot("first");
    assert.match(await page.textContent("#lobby-list"), /或者先看看电视/);
    if (!touch) assert.equal(await focused(), "lobby-search");

    // Lobby search supports links and Escape clears it.
    await page.fill("#lobby-search", "https://live.bilibili.com/5050");
    await page.waitForSelector("#lobby-list .link-card");
    await page.keyboard.press("Escape");
    assert.equal(await page.inputValue("#lobby-search"), "");

    // Open the panel to check empty favorites and full panel flows.
    await reopen();
    assert.match(await page.textContent("#favorites-list"), /收藏还是空的/);

    // One field takes links and names. Bad links explain themselves.
    await page.fill("#panel-search", "https://live.bilibili.com/");
    assert.match(await page.textContent("#search-results"), /没有有效的 Bilibili/);
    await page.evaluate(() => { window.clipboard = "看看这个 https://live.bilibili.com/5050?from=x 很好看"; });
    await page.fill("#panel-search", "");
    await page.focus("#panel-search");
    await page.keyboard.press("Control+v");
    await page.waitForSelector(".link-card");
    assert.equal(await page.inputValue("#panel-search"), "https://live.bilibili.com/5050");
    await reachable(page, "link");
    await shot("link");
    await page.click(".link-save");
    assert.equal(await page.textContent(".link-save"), "已收藏");
    for (const link of ["https://www.huya.com/1", "https://live.bilibili.com/7070"]) {
      await page.fill("#panel-search", link);
      await page.click(".link-save");
    }
    await page.keyboard.press("Escape");
    assert.equal(await has("settings-open"), true, "Escape clears the search before closing");
    assert.equal(await page.inputValue("#panel-search"), "");

    // Rooms that can be watched come first; both groups keep the library order.
    await page.waitForFunction(() => document.querySelectorAll("#favorites-list .list-heading").length === 2);
    const order = ["Bilibili 7070", "Bilibili 5050", "虎牙 1"];
    assert.deepEqual(await names("#favorites-list"), order);
    assert.deepEqual(await page.locator("#favorites-list .list-heading").allTextContents(), ["现在能看", "未开播"]);
    await shot("favorites-strip");

    // The line of faces follows the same order: live first, then offline.
    assert.deepEqual(await names("#favorite-strip"), order);
    await reachable(page, "home");
    await page.click("#favorites-all");
    await settle(300);
    await shot("favorites");

    // Removing is one tap and can be undone in place.
    await page.click('#favorites-list [data-source-id="bilibili:7070"] .row-save');
    assert.deepEqual(await names("#favorites-list"), order.slice(1));
    await settle(300);
    await shot("undo");
    await page.click("#panel-notice-undo");
    assert.deepEqual(await names("#favorites-list"), order);

    // Escape steps back to the home page before anything closes.
    await page.keyboard.press("Escape");
    assert.equal(await page.getAttribute("#settings-panel", "data-list"), "home");
    assert.equal(await has("settings-open"), true);
    await page.click("#favorites-all");
    await settle(300);

    // Choosing keeps the panel on a large screen and returns to the picture on a small one.
    await page.click('#favorites-list [data-source-id="bilibili:5050"] .row-play');
    await page.waitForFunction(() => window.requests.length === 1);
    assert.deepEqual(await page.evaluate(() => window.requests[0]), { source: "https://live.bilibili.com/5050", lineIndex: 0, bitrate: 0 });
    await settle();
    assert.equal(await has("settings-open"), !(small || touch));
    await reopen();
    assert.equal(await page.locator("#favorites-list .is-current").getAttribute("data-source-id"), "bilibili:5050");
    assert.deepEqual((await names("#favorites-list")).filter(x => x !== "Anchor 5050"), ["Bilibili 7070", "虎牙 1"], "switching does not reorder");
    await reachable(page, "watching");
    await shot("watching");
    assert.equal(await page.isVisible("#now-title"), true, "offline keeps the title over the picture");
    assert.equal(await page.isVisible("#control-bar"), false, "offline hides the control bar");
    assert.equal(await page.isVisible("#playback-notice"), true, "offline shows centered notice");
    assert.equal(await page.isVisible("#quality-select"), false, "nothing to choose while the room is offline");
    if (await has("settings-open")) {
      await page.click("#list-trigger");
      await settle();
      assert.equal(await page.isVisible("#notice-other"), true, "offline offers Watch Other when panel is closed");
      await page.click("#notice-other");
      await settle();
      assert.equal(await has("settings-open"), true, "Watch Other opens the panel");
    }

    // The channel list grows while scrolling and stays put after choosing.
    await page.click("#favorites-back");
    await page.waitForSelector("#tv-common .source-row, #tv-common .list-empty");
    assert.equal(await page.isVisible("#iptv-country"), false, "filters stay off the home page");
    await shot("home");
    await page.click("#tv-all");
    await page.waitForSelector("#iptv-list .source-row");
    await settle(300);
    const columns = await page.locator("#iptv-list").evaluate(node => getComputedStyle(node).gridTemplateColumns.split(" ").length);
    assert.equal(columns, 4);
    await reachable(page, "channels");
    const firstBatch = await page.locator("#iptv-list .source-row").count();
    await page.evaluate(() => { const list = document.getElementById("panel-view-iptv"); list.scrollTop = list.scrollHeight; });
    await page.waitForFunction(n => document.querySelectorAll("#iptv-list .source-row").length > n, firstBatch);
    await page.locator('#iptv-list [data-source-id="iptv:Ch30.jp"] .row-play').scrollIntoViewIfNeeded();
    const top = await page.evaluate(() => document.getElementById("panel-view-iptv").scrollTop);
    assert(top > 300);
    await page.locator('#iptv-list [data-source-id="iptv:Ch30.jp"]').hover();
    await page.click('#iptv-list [data-source-id="iptv:Ch30.jp"] .row-save');
    assert.equal(await page.locator('#tv-common [data-source-id="iptv:Ch30.jp"]').count(), 1);
    // Saving inserts a row above the grid; bring the tile back into view.
    await page.locator('#iptv-list [data-source-id="iptv:Ch30.jp"] .row-play').scrollIntoViewIfNeeded();
    await page.click('#iptv-list [data-source-id="iptv:Ch30.jp"] .row-play');
    await page.waitForFunction(() => window.requests.at(-1)?.source === "iptv://channel/Ch30.jp");
    await settle();
    await reopen();
    const kept = await page.evaluate(() => document.getElementById("panel-view-iptv").scrollTop);
    assert(Math.abs(kept - top) < 180, `list position kept: ${top} -> ${kept}`);
    await shot("channels");
    await page.click("#iptv-back");
    await page.click('[data-region="JP"]');
    assert.equal(await page.getAttribute("#settings-panel", "data-list"), "iptv");
    assert.match(await page.textContent("#iptv-summary"), /^100 个频道/);
    await page.click("#iptv-country");
    await page.click('#iptv-country-options [data-value="FR"]');
    assert.match(await page.textContent("#iptv-summary"), /^100 个频道/);
    await page.click("#iptv-country");
    await page.click('#iptv-country-options [data-value=""]');

    // Search covers favorites and channels; Enter plays the first result (Ch0.jp, which plays live).
    await page.fill("#panel-search", "news");
    await page.waitForSelector("#search-results .source-row");
    assert.deepEqual(await names("#search-results"), ["News"]);
    await shot("search");
    await page.press("#panel-search", "Enter");
    await page.waitForFunction(() => document.getElementById("app").dataset.phase === "playing");
    await settle();
    // A channel that put a picture on screen gets its dot.
    await reopen();
    await page.fill("#panel-search", "");
    await page.waitForSelector('#iptv-list [data-source-id="iptv:Ch0.jp"].is-seen', { state: "attached" });

    // Escape leaves the channel directory for the home page first.
    assert.equal(await page.getAttribute("#settings-panel", "data-list"), "iptv");
    await page.focus("#panel-search");
    await page.keyboard.press("Escape");
    assert.equal(await page.getAttribute("#settings-panel", "data-list"), "home");
    assert.equal(await has("settings-open"), true);

    // Expanding shrinks the picture into the bar above the page; the bar brings it back.
    if (!small) {
      const size = () => page.evaluate(() => { const box = document.getElementById("live-video").getBoundingClientRect(); return [box.width, box.height]; });
      const full = await size();
      await motion(page, "#panel-expand", "#live-video", "width", reduced);
      await settle();
      assert.deepEqual(await size(), [128, 72]);
      assert.equal(await page.textContent("#mini-title"), await page.textContent("#current-room-title"));
      await reachable(page, "expanded");
      await shot("expanded");
      await page.click("#mini-play");
      assert.equal(await page.getAttribute("#app", "data-phase"), "paused");
      await page.click("#mini-play");
      await page.click("#mini-restore");
      await settle();
      assert.deepEqual(await size(), full);
      await page.click("#panel-expand");
      await page.keyboard.press("Escape");
      await settle();
      assert.equal(await has("panel-expanded"), false, "Escape leaves the expanded page first");
      assert.equal(await has("settings-open"), true);
    } else assert.equal(await page.isVisible("#panel-expand"), false);
    if (await has("settings-open")) { await page.click("#list-trigger"); await settle(); }

    // HUD controls while playing: reachable, mute/slider, pause/resume, stats card, auto-hide & menu hold.
    const hudVisible = () => page.evaluate(() => getComputedStyle(document.getElementById("hud")).visibility === "visible");
    assert.equal(await hudVisible(), true, "HUD is visible after starting playback");
    await reachable(page, "hud playing");
    assert.equal(await page.locator("#control-bar").evaluate(node => getComputedStyle(node).opacity), "1", "shown controls are not dimmed");
    await shot("hud");

    // Volume toggle and slider (hidden on narrow containers <= 480px).
    await page.click("#volume-toggle");
    assert.equal(await page.locator("#live-video").evaluate(v => v.muted), true);
    await page.click("#volume-toggle");
    assert.equal(await page.locator("#live-video").evaluate(v => v.muted), false);
    if (width > 480) {
      assert.equal(await page.isVisible("#volume-slider"), true, "slider visible on wide view");
      await page.locator("#volume-slider").evaluate(el => { el.value = "50"; el.dispatchEvent(new Event("input", { bubbles: true })); });
      assert.equal(await page.locator("#live-video").evaluate(v => Math.round(v.volume * 100)), 50);
    } else {
      assert.equal(await page.isVisible("#volume-slider"), false, "slider hidden on narrow view");
    }

    // Pause and resume from the control bar.
    await page.click("#play-toggle");
    assert.equal(await page.getAttribute("#app", "data-phase"), "paused");
    await page.click("#play-toggle");
    assert.equal(await page.getAttribute("#app", "data-phase"), "playing");

    // Stats card stays visible even after the control bar auto-hides.
    await page.click("#stats-toggle");
    assert.equal(await page.isVisible("#stats-card"), true);
    await shot("stats");
    // Open quality menu: HUD must stay visible past the 2s idle timeout while a menu is open.
    await page.click("#quality-select");
    await page.waitForSelector("#quality-select-options:popover-open");
    await page.waitForTimeout(2300);
    assert.equal(await hudVisible(), true, "HUD stays visible while quality menu is open");
    await page.keyboard.press("Escape");
    await page.evaluate(() => document.activeElement?.blur());

    // Wait for HUD auto-hide (move pointer to center away from HUD controls and wait > 2s).
    await page.mouse.move(width / 2, height / 2);
    await page.waitForFunction(() => getComputedStyle(document.getElementById("hud")).visibility === "hidden", null, { timeout: 6000 });
    assert.equal(await page.isVisible("#stats-card"), true, "stats card remains visible after HUD hides");

    if (touch) {
      // First touch tap while HUD is hidden wakes the controls without pressing the button underneath.
      const playBox = await page.locator("#play-toggle").boundingBox();
      await page.touchscreen.tap(playBox.x + playBox.width / 2, playBox.y + playBox.height / 2);
      assert.equal(await hudVisible(), true, "first tap wakes HUD");
      assert.equal(await page.getAttribute("#app", "data-phase"), "playing", "first tap does not pause");
      // Second tap on the video uncovers the picture again.
      await page.touchscreen.tap(width / 2, height / 2);
      await page.waitForFunction(() => getComputedStyle(document.getElementById("hud")).visibility === "hidden", null, { timeout: 3000 });
      await page.touchscreen.tap(width / 2, height / 2);
      assert.equal(await hudVisible(), true);
    } else {
      await page.mouse.move(width / 2 + 20, height / 2);
      assert.equal(await hudVisible(), true, "mouse move wakes HUD");
    }
    await page.click("#stats-toggle");
    await page.waitForFunction(() => getComputedStyle(document.getElementById("stats-card")).visibility === "hidden");

    // Saving from the HUD title when the panel is closed shows confirmation inside the HUD.
    await page.click("#current-save");
    await page.waitForSelector("#hud .panel-notice.is-visible");
    await page.click("#current-save");
    await page.waitForSelector("#hud #panel-notice-undo:not([hidden])");
    await page.click("#panel-notice-undo");
    assert.equal(await page.getAttribute("#current-save", "aria-pressed"), "true");
    // Unsave Ch0.jp again so final favorites list matches expectation.
    await page.click("#current-save");
    await page.waitForSelector("#hud .panel-notice.is-visible");

    await reopen();
    if (await page.inputValue("#panel-search")) await page.click("#panel-search-clear");
    if (width === 640) {
      assert.equal(await page.isVisible("#control-bar"), false, "control bar hides when remaining width is too narrow");
    }

    // Animated from the real control, both ways.
    const quick = { "#list-trigger": ["#settings-panel", width < height && width <= 760 ? "top" : "left"] };
    for (const [trigger, [target, dimension]] of Object.entries(quick)) {
      const there = await motion(page, trigger, target, dimension, reduced);
      const back = await motion(page, trigger, target, dimension, reduced);
      assert(Math.abs(there[0] - back[1]) < 1, `${trigger} returns to where it started`);
    }

    // Pinning is the only thing that narrows the picture.
    const picture = () => page.evaluate(() => document.getElementById("live-video").getBoundingClientRect().width);
    assert.equal(await picture(), width);
    if (width >= 960 && !small) {
      await page.click("#panel-pin");
      await settle();
      assert.equal(await picture(), width - 400);
      await shot("pinned");
      await page.click("#live-video", { position: { x: 200, y: height / 2 } });
      assert.equal(await has("settings-open"), true, "a pinned panel stays when the picture is clicked");
      await page.click("#panel-pin");
      await settle();
      assert.equal(await picture(), width);
    } else assert.equal(await page.isVisible("#panel-pin"), false);

    // Preferences open in an independent centered modal directly from the gear button.
    await page.click("#settings-trigger");
    await settle();
    assert.equal(await has("preferences-open"), true);
    await reachable(page, "preferences", "#settings-modal");
    await shot("preferences");
    const before = await page.evaluate(() => window.requests.length);
    await page.click("#bilibili-login");
    await page.waitForSelector('#bilibili-account[data-status="authenticated"]');
    await page.click("#bilibili-logout");
    await page.waitForSelector('#bilibili-account[data-status="guest"]');
    assert.equal(await page.evaluate(() => window.requests.length), before, "account changes leave a television channel alone");
    await page.click("#settings-tab-appearance");
    await settle(200);
    await reachable(page, "appearance", "#settings-modal");
    await shot("appearance");
    await page.click('.palette-options label:has([value="ice"])');
    assert.equal(await page.getAttribute("#app", "data-palette"), "ice");
    await page.evaluate(() => document.activeElement.blur());
    await page.keyboard.press("Escape");
    assert.equal(await has("preferences-open"), false, "Escape closes preferences modal first");
    assert.equal(await has("settings-open"), true, "list panel remains open underneath");
    await settle();
    await page.focus("#panel-search");
    await page.keyboard.press("Escape");
    assert.equal(await has("settings-open"), false);
    assert.equal(await focused(), "list-trigger");
    await settle();
    await page.keyboard.press("Control+l");
    assert.equal(await focused(), "panel-search");
    await settle();
    await page.click("#live-video", { position: { x: 40, y: 100 } });
    assert.equal(await has("settings-open"), false, "clicking the picture closes the panel");

    // Restart restores the last source, the library order and the palette.
    await page.reload();
    await page.waitForFunction(() => window.requests[0]?.source === "iptv://channel/Ch0.jp");
    assert.deepEqual((await page.$$eval("#favorites-list .source-row", rows => rows.map(row => row.dataset.sourceId))),
      ["iptv:Ch30.jp", "bilibili:7070", "bilibili:5050", "huya:1"]);
    assert.equal(await page.locator("#tv-common .source-row").first().getAttribute("data-source-id"), "iptv:Ch30.jp");
    assert.equal(await page.getAttribute("#app", "data-palette"), "ice");
    await page.keyboard.press("m");
    assert.equal(await page.locator("#live-video").evaluate(v => v.muted), true);
    await checkDanmaku(page, { has, settle, shot, touch, height });
    assert.deepEqual(errors, []);
    console.log("ok", label);
  } catch (error) {
    await shot("FAIL");
    console.error("FAIL", label, error.message.split("\n").slice(0, 14).join("\n"));
    process.exitCode = 1;
  } finally {
    await context.close();
  }
}

(async () => {
  const engine = playwright[flags.engine || "chromium"];
  const browser = await engine.launch(flags.channel ? { channel: flags.channel } : {});
  const layouts = [
    [1280, 720], [390, 844, { touch: true }], [844, 390, { touch: true }],
    [640, 360], [390, 844, { reduced: true }], [1280, 720, { reduced: true }],
    [1280, 720, { windows: true }], [640, 360, { windows: true }],
  ];
  try {
    // Three at a time: quick, without starving the animation samples.
    const next = async () => { while (layouts.length) await check(browser, ...layouts.shift()); };
    await Promise.all([next(), next(), next()]);
  } finally {
    await browser.close();
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
