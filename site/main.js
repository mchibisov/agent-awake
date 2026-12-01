(() => {
  "use strict";
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const root = document.documentElement;
  const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const fine = matchMedia("(hover: hover) and (pointer: fine)").matches;
  const params = new URLSearchParams(location.search);
  const forcedRaw = params.get("scene");
  const forced = forcedRaw === "closed" ? "working" : forcedRaw;
  if (forced) root.classList.add("is-capture");

  const SITE = { support: "https://boosty.to/" };
  const LANGS = ["en", "ru"];
  const DICTS = window.AGENT_AWAKE_I18N || { en: {}, ru: {} };
  const esc = (s) => String(s).replace(/[&<>]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;" })[c]);

  const pick = (dict, path) => path.split(".").reduce((value, key) => (value == null ? value : value[key]), dict);
  let lang = "en";
  let booted = false;
  const t = (path) => pick(DICTS[lang], path) ?? pick(DICTS.en, path) ?? path;

  function storedLang() {
    try { return localStorage.getItem("agent-awake-lang"); } catch { return null; }
  }

  const initial = LANGS.includes(params.get("lang")) ? params.get("lang")
    : LANGS.includes(storedLang()) ? storedLang()
    : /^ru\b/i.test(navigator.language || "") ? "ru" : "en";

  function applyLang(next) {
    lang = LANGS.includes(next) ? next : "en";
    root.lang = lang;
    root.dataset.lang = lang;

    $$("[data-i18n]").forEach((el) => { el.innerHTML = t(el.dataset.i18n); });
    $$("[data-i18n-attr]").forEach((el) => {
      el.dataset.i18nAttr.split(";").forEach((pair) => {
        const split = pair.indexOf(":");
        if (split < 1) return;
        el.setAttribute(pair.slice(0, split).trim(), t(pair.slice(split + 1).trim()));
      });
    });

    $$("[data-set-lang]").forEach((button) => {
      button.setAttribute("aria-pressed", String(button.dataset.setLang === lang));
    });

    if (booted) {
      if (S.content !== "") S.content = "";
      if (S.state) setState(S.state);
      syncControls();
      syncPause();
      setPop(P.mode);
      if (diy) renderDiy(diyCount);
    }
  }

  function chooseLang(next, persist) {
    applyLang(next);
    if (persist) {
      try { localStorage.setItem("agent-awake-lang", lang); } catch { /* private mode */ }
    }
    const url = new URL(location.href);
    if (lang === "en") url.searchParams.delete("lang");
    else url.searchParams.set("lang", lang);
    history.replaceState(null, "", url);
  }

  applyLang(initial);
  $$("[data-set-lang]").forEach((button) => {
    button.addEventListener("click", () => chooseLang(button.dataset.setLang, true));
  });
  $$("[data-support]").forEach((link) => { link.href = SITE.support; });

  /* Keyboard and desktop scene */
  const keys = $(".laptop__keys");
  const rows = [
    ["esc", ...Array.from({ length: 12 }, (_, i) => "F" + (i + 1)), ""],
    ["~", ..."1234567890-=", ["delete", 1.65]],
    [["tab", 1.55], ..."QWERTYUIOP[]", "\\"],
    [["caps", 1.8], ..."ASDFGHJKL;'", ["return", 1.9]],
    [["shift", 2.2], ..."ZXCVBNM,./", ["shift", 2.2]],
    ["fn", "ctrl", "opt", ["cmd", 1.45], ["", 5.4], ["cmd", 1.45], "opt", "←", "↑↓", "→"],
  ];
  keys.innerHTML = rows.map((row) => "<div>" + row.map((key) => {
    const [label, width] = Array.isArray(key) ? key : [key, 1];
    return `<span style="--key-width:${width}">${esc(label)}</span>`;
  }).join("") + "</div>").join("");

  function buildShell(container, colors) {
    colors.forEach((color, index) => {
      const layer = document.createElement("span");
      layer.className = "laptop__layer";
      layer.style.setProperty("--depth", (index + 1) / colors.length);
      layer.style.setProperty("--metal", color);
      container.append(layer);
    });
  }
  buildShell($("[data-chassis]"), ["#c3c9d1", "#aeb6c2", "#a2aab6", "#979eab", "#8e96a3", "#858d9a", "#7b8391", "#707988", "#626c7b"]);
  buildShell($("[data-lid-shell]"), ["#8f98a7", "#a3abb8", "#b9c0ca", "#cbd1da", "#dee2e9"]);

  const dictAgent = (key) => t("agents." + key);
  const scene = $("[data-scene]"), stage = $("[data-stage]", scene);
  const lid = $("[data-lid-toggle]", scene), pause = $("[data-pause]", scene);
  const win = $("[data-win]", scene), title = $("[data-win-title]", win), workspace = $("[data-workspace]", win);
  const caption = $("[data-scene-caption]", scene);
  const app = $(".appcard");
  const modes = $$("[data-mode-btn]", scene), agentButtons = $$("[data-agent-btn]", scene);
  const closedStates = ["working", "done", "asleep", "dead"];
  const timelines = {
    on: { close: 3.4, done: 7.2, sleep: 8.7, open: 9.7, end: 13 },
    off: { close: 3.4, open: 6.2, end: 9.5 },
  };
  const S = {
    agent: "codex", mode: "on", agentPinned: false, modePinned: false,
    time: 0, state: "", content: "", playing: !reduced && !forced, visible: false,
  };

  function head(key) {
    const agent = dictAgent(key);
    if (key === "claude") return `<div class="t-head"><span class="l-acc">${esc(agent.head)}</span><span class="l-dim">${esc(agent.home)}</span></div>`;
    if (key === "codex") return `<p><b class="l-user">&gt;_ ${esc(agent.head)}</b> <span class="l-dim">${esc(agent.home)}</span></p><p class="l-dim">&nbsp;</p>`;
    return `<p class="l-dim">${esc(agent.head)}</p>`;
  }
  function userLine(key, text) {
    if (key === "codex") return `<p class="t-band">› ${esc(text)}</p>`;
    if (key === "claude") return `<p class="l-user">&gt; ${esc(text)}</p>`;
    return `<p class="t-bar">${esc(text)}</p>`;
  }
  function stepLine(key, text, className) {
    const bullet = key === "codex" ? "• " : key === "claude" ? "● " : "";
    return `<p class="${className || ""}">${bullet}${esc(text)}</p>`;
  }
  function spinLine(key) {
    if (key === "claude") return `<p class="spin">· ${esc(t("sceneUi.working"))} <span class="l-dim">(${esc(t("sceneUi.esc"))})</span></p>`;
    if (key === "opencode") return `<p class="l-dim"><span class="spin">■■■</span>□□□ ${esc(t("sceneUi.interrupt"))}</p>`;
    return `<p class="l-dim"><span class="spin">•</span> ${esc(t("sceneUi.working"))}</p>`;
  }
  function footLine(key) {
    if (key === "codex") return `<p class="t-foot">› ${esc(t("sceneUi.ask"))} <span class="cur"></span></p>`;
    if (key === "claude") return `<div class="t-input">&gt; <span class="cur"></span></div><p class="t-foot">⏵⏵ ${esc(t("sceneUi.autoMode"))}</p>`;
    return `<p class="t-foot"><span class="l-acc">${esc(t("sceneUi.build"))}</span> · ${esc(t("sceneUi.opus"))} <span class="cur"></span></p>`;
  }

  function renderWorkspace(progress, result) {
    const agent = dictAgent(S.agent);
    const content = `${lang}:${S.agent}:${progress}:${result || ""}`;
    if (S.content === content) return;
    S.content = content;
    let output = head(S.agent) + userLine(S.agent, agent.task);
    agent.steps.slice(0, progress).forEach((line, index) => {
      output += stepLine(S.agent, line, index === 0 ? "l-dim" : "");
    });
    if (result === "ok") output += stepLine(S.agent, t("sceneUi.passed"), "l-ok");
    else if (result === "fail") output += stepLine(S.agent, t("sceneUi.interrupted"), "l-fail");
    else if (progress >= 1) output += spinLine(S.agent);
    workspace.innerHTML = output + footLine(S.agent);
  }

  const captionKeys = {
    open: "hero.captionOpen", working: "hero.captionWorking", done: "hero.captionDone",
    asleep: "hero.captionAsleep", result: "hero.captionResult", dead: "hero.captionDead", fail: "hero.captionFail",
  };

  function syncApp() {
    if (!app) return;
    const off = S.mode === "off";
    const asleep = off || S.state === "asleep" || S.state === "dead";
    let heading = t("hero.appAwake"), sub = t("hero.subWorking");
    if (off) { heading = t("hero.appSleep"); sub = t("hero.subOff"); }
    else if (S.state === "asleep" || S.state === "dead") { heading = t("hero.appSleep"); sub = t("hero.subAsleep"); }
    else if (S.state === "done" || S.state === "result") { sub = t("hero.subDone"); }
    else if (closedStates.includes(S.state)) { sub = t("hero.subClosed"); }
    sub = sub.replace("{name}", dictAgent(S.agent).name);
    const headingEl = $("[data-app-title]", app), subEl = $("[data-app-sub]", app);
    if (headingEl.textContent !== heading) headingEl.textContent = heading;
    if (subEl.textContent !== sub) subEl.textContent = sub;
    app.dataset.mood = asleep ? "asleep" : "awake";
    $$("[data-app-seg]", app).forEach((seg) => {
      seg.classList.toggle("is-on", seg.dataset.appSeg === (off ? "off" : "auto"));
    });
  }

  function setState(state, progress = 4) {
    renderWorkspace(progress, state === "result" || state === "done" || state === "asleep" ? "ok" : state === "fail" ? "fail" : "");
    const text = t(captionKeys[state] || "hero.captionOpen").replace("{name}", dictAgent(S.agent).name);
    if (caption.textContent !== text) caption.textContent = text;
    if (S.state === state) return;
    S.state = state;
    scene.dataset.state = state;
    lid.setAttribute("aria-label", closedStates.includes(state) ? t("hero.lidOpen") : t("hero.lidClose"));
    syncApp();
  }

  function syncControls() {
    const agent = dictAgent(S.agent);
    win.dataset.theme = S.agent;
    scene.dataset.agent = S.agent;
    title.textContent = agent.title;
    scene.dataset.mode = S.mode;
    modes.forEach((button) => button.setAttribute("aria-pressed", String(button.dataset.modeBtn === S.mode)));
    agentButtons.forEach((button) => button.setAttribute("aria-pressed", String(button.dataset.agentBtn === S.agent)));
    syncApp();
  }

  function syncPause() {
    pause.textContent = S.playing ? t("hero.pause") : t("hero.resume");
  }

  function showTime() {
    const time = S.time, limits = timelines[S.mode];
    if (time < limits.close) setState("open", Math.min(4, Math.floor(time / 0.72)));
    else if (time >= limits.open) setState(S.mode === "on" ? "result" : "fail");
    else if (S.mode === "off") setState("dead");
    else if (time < limits.done) setState("working");
    else if (time < limits.sleep) setState("done");
    else setState("asleep");
  }

  function restart() {
    S.time = 0;
    syncControls();
    if (reduced || forced) setState(S.mode === "on" ? "working" : "dead");
    else showTime();
  }

  syncControls();
  modes.forEach((button) => button.addEventListener("click", () => {
    S.mode = button.dataset.modeBtn;
    S.modePinned = true;
    restart();
  }));
  agentButtons.forEach((button) => button.addEventListener("click", () => {
    S.agent = button.dataset.agentBtn;
    S.agentPinned = true;
    if (forced || reduced) {
      syncControls();
      setState(S.state);
    } else restart();
  }));

  lid.addEventListener("click", () => {
    const limits = timelines[S.mode];
    if (closedStates.includes(S.state)) S.time = limits.open;
    else {
      S.time = limits.close;
      if (S.mode === "on" && S.playing) particles.burst = 10;
    }
    showTime();
  });
  pause.hidden = Boolean(reduced || forced);
  syncPause();
  pause.addEventListener("click", () => {
    S.playing = !S.playing;
    pause.setAttribute("aria-pressed", String(!S.playing));
    syncPause();
    scheduleFrame();
  });

  if (forced) {
    const state = ["open", "working", "done", "asleep", "result", "fail", "dead"].includes(forced) ? forced : "open";
    if (state === "dead" || state === "fail") S.mode = "off";
    syncControls();
    setState(state);
  } else restart();

  /* Sparks: a full-bleed canvas over the hero. They rise from the lit lid seam like dust in a
     beam, drift a little, and step aside from the pointer. The hero's silver light eases after it. */
  const hero = $(".hero"), canvas = $(".sparks", hero);
  const reflection = $(".hero__reflection", hero);
  const ctx = !reduced && !forced && canvas.getContext("2d");
  const gap = $(".laptop__gap", stage);
  const particles = { list: [], budget: 0, burst: 0, pointer: null, width: 0, height: 0, scale: 1, x: 0, y: 0, span: 0, drawn: false, puff: null };
  let bounds;

  function measureStage() {
    bounds = canvas.getBoundingClientRect();
    const seam = gap.getBoundingClientRect(), stageBox = stage.getBoundingClientRect();
    particles.width = bounds.width;
    particles.height = bounds.height;
    particles.x = seam.left - bounds.left + seam.width / 2;
    particles.y = seam.top - bounds.top + seam.height / 2;
    particles.span = seam.width;
    stage.style.setProperty("--seam-y", seam.top - stageBox.top + seam.height / 2 + "px");
    if (ctx) {
      particles.scale = Math.min(devicePixelRatio || 1, 1.5);
      canvas.width = Math.round(bounds.width * particles.scale);
      canvas.height = Math.round(bounds.height * particles.scale);
      particles.drawn = false;
    }
  }
  const resize = new ResizeObserver(measureStage);
  resize.observe(stage);
  resize.observe(canvas);
  addEventListener("scroll", () => { bounds = null; }, { passive: true });

  function pointAt(event) {
    bounds ||= canvas.getBoundingClientRect();
    const x = event.clientX - bounds.left, y = event.clientY - bounds.top, now = performance.now();
    const last = particles.pointer;
    const elapsed = last ? Math.max(8, now - last.t) / 1000 : 0;
    particles.pointer = {
      x, y, t: now,
      vx: last ? last.vx * 0.6 + ((x - last.x) / elapsed) * 0.4 : 0,
      vy: last ? last.vy * 0.6 + ((y - last.y) / elapsed) * 0.4 : 0,
    };
  }

  const light = { x: 0, y: 0, tx: 0, ty: 0, id: 0, on: false };
  function moveLight() {
    light.id = 0;
    light.x += (light.tx - light.x) * 0.075;
    light.y += (light.ty - light.y) * 0.075;
    reflection.style.setProperty("--light-x", light.x.toFixed(1) + "px");
    reflection.style.setProperty("--light-y", light.y.toFixed(1) + "px");
    if (Math.abs(light.tx - light.x) + Math.abs(light.ty - light.y) > 0.5) light.id = requestAnimationFrame(moveLight);
  }

  if (ctx) {
    if (fine) {
      hero.addEventListener("pointermove", (event) => {
        pointAt(event);
        const box = hero.getBoundingClientRect();
        light.tx = event.clientX - box.left;
        light.ty = event.clientY - box.top;
        if (!light.on) {
          light.on = true;
          light.x = light.tx; light.y = light.ty;
          reflection.classList.add("is-tracking");
        }
        light.id ||= requestAnimationFrame(moveLight);
      }, { passive: true });
      hero.addEventListener("pointerleave", () => {
        particles.pointer = null;
        light.on = false;
        reflection.classList.remove("is-tracking");
      });
    } else {
      /* Touch: a tap blows the nearby sparks away once; holding a finger keeps them off it.
         Scrolling cancels the pointer, so the sparks never follow the page. */
      hero.addEventListener("pointerdown", (event) => {
        pointAt(event);
        particles.puff = { x: particles.pointer.x, y: particles.pointer.y };
      }, { passive: true });
      hero.addEventListener("pointermove", (event) => {
        if (particles.pointer) pointAt(event);
      }, { passive: true });
      ["pointerleave", "pointercancel", "pointerup"].forEach((type) =>
        hero.addEventListener(type, () => { particles.pointer = null; }, { passive: true }));
    }
  }

  function drawParticles(dt) {
    if (!ctx) return;
    const p = particles;
    const emitting = S.state === "working" && S.time > timelines.on.close + 0.68;
    if (emitting) {
      const limit = fine ? 140 : 90;
      p.budget += dt * (fine ? 26 : 20) + p.burst;
      p.burst = 0;
      while (p.budget >= 1 && p.list.length < limit) {
        const side = Math.random() * 2 - 1;
        p.list.push({
          x: p.x + side * p.span * 0.46, y: p.y + (Math.random() - 0.5) * 3,
          vx: side * 9 + (Math.random() - 0.5) * 10, vy: -10 - Math.random() * 14, rise: 26 + Math.random() * 30,
          sway: 4 + Math.random() * 9, freq: 0.6 + Math.random() * 0.9, phase: Math.random() * 6.3,
          life: 0, max: 4 + Math.random() * 3, radius: 0.7 + Math.random() * 0.95,
        });
        p.budget--;
      }
      p.budget = Math.min(p.budget, 1);
    } else {
      p.budget = 0;
      if (S.state !== "working") p.burst = 0;
    }

    const puff = p.puff;
    p.puff = null;
    if (!p.list.length && !p.drawn) return;
    ctx.setTransform(p.scale, 0, 0, p.scale, 0, 0);
    ctx.clearRect(0, 0, p.width, p.height);
    p.drawn = p.list.length > 0;
    const reach = fine ? 170 : 130;
    if (p.pointer) {
      const calm = Math.exp(-dt * 6);
      p.pointer.vx *= calm;
      p.pointer.vy *= calm;
    }
    for (let i = p.list.length - 1; i >= 0; i--) {
      const dot = p.list[i];
      dot.life += dt * (S.state === "working" ? 1 : 2.4);
      if (dot.life >= dot.max) { p.list.splice(i, 1); continue; }
      if (p.pointer) {
        const x = dot.x - p.pointer.x, y = dot.y - p.pointer.y;
        const distance = Math.hypot(x, y);
        if (distance < reach && distance > 0.1) {
          const near = (1 - distance / reach) ** 1.5;
          const push = near * 620 * dt;
          dot.vx += (x / distance) * push + p.pointer.vx * near * dt * 5;
          dot.vy += (y / distance) * push + p.pointer.vy * near * dt * 5;
        }
      }
      if (puff) {
        const x = dot.x - puff.x, y = dot.y - puff.y, distance = Math.hypot(x, y);
        if (distance < 150 && distance > 0.1) {
          const kick = (1 - distance / 150) * 150;
          dot.vx += (x / distance) * kick;
          dot.vy += (y / distance) * kick;
        }
      }
      const drag = Math.exp(-dt * 1.4);
      dot.vx *= drag;
      dot.vy += (-dot.rise - dot.vy) * (1 - drag);
      dot.x += (dot.vx + Math.sin(dot.life * dot.freq * 2 + dot.phase) * dot.sway) * dt;
      dot.y += dot.vy * dt;
      ctx.fillStyle = dot.radius > 1.35 ? "#ffdf9c" : "#ffad49";
      ctx.globalAlpha = 0.85 * Math.min(1, dot.life * 3, (dot.max - dot.life) / 1.4);
      ctx.beginPath();
      ctx.arc(dot.x, dot.y, dot.radius, 0, Math.PI * 2);
      ctx.fill();
    }
    ctx.globalAlpha = 1;
  }

  let frameId = 0, lastFrame = 0;
  function scheduleFrame() {
    if (!S.playing || !S.visible || document.hidden) {
      if (frameId) cancelAnimationFrame(frameId);
      frameId = lastFrame = 0;
    } else if (!frameId) frameId = requestAnimationFrame(frame);
  }

  function frame(now) {
    frameId = 0;
    const dt = lastFrame ? Math.min(0.06, (now - lastFrame) / 1000) : 0;
    lastFrame = now;
    S.time += dt;
    if (S.time >= timelines[S.mode].end) {
      if (!S.modePinned) S.mode = S.mode === "on" ? "off" : "on";
      if (!S.agentPinned && S.mode === "on") S.agent = ["codex", "claude", "opencode"][(["codex", "claude", "opencode"].indexOf(S.agent) + 1) % 3];
      restart();
    } else showTime();
    drawParticles(dt);
    scheduleFrame();
  }

  if (S.playing) {
    new IntersectionObserver(([entry]) => {
      S.visible = entry.isIntersecting;
      scheduleFrame();
    }).observe(stage);
    document.addEventListener("visibilitychange", scheduleFrame);
  }

  /* ---------- Buttons follow the pointer with a warm spot ---------- */
  if (fine && !reduced) {
    $$(".btn").forEach((el) => el.addEventListener("pointermove", (e) => {
      const b = el.getBoundingClientRect();
      el.style.setProperty("--px", (e.clientX - b.left) + "px");
      el.style.setProperty("--py", (e.clientY - b.top) + "px");
    }, { passive: true }));
  }

  /* ---------- DIY terminal in the hacks block ---------- */
  const diy = $("[data-diy]");
  const DIY = [
    ['p', "$ ", "sudo pmset -a disablesleep 1"],
    ['', "", "Password: ••••••••"],
    ['p', "$ ", "caffeinate -dimsu &"],
    ['', "", "[1] 48213"],
    ['p', "$ ", "cat ~/bin/keep-awake.sh"],
    ['', "", "while pgrep -q claude; do sleep 60; done"],
    ['', "", "sudo pmset -a disablesleep 0  ", "hacks.dontForget"],
    ['p', "$ ", "crontab -e"],
    ['', "", "*/5 * * * * ~/bin/check-agent.sh"],
    ['p', "$ ", "pmset -g | grep -i sleep"],
    ['w', "", " SleepDisabled  1"],
  ];
  let diyCount = 0;
  function renderDiy(n) {
    if (!diy) return;
    diyCount = n;
    diy.innerHTML = DIY.slice(0, n).map(([kind, prompt, text, comment]) =>
      (prompt ? `<span class="p">${prompt}</span>` : "") +
      (kind === "w" ? `<span class="w">${esc(text)}</span>` : esc(text)) +
      (comment ? `<span class="c">${esc(t(comment))}</span>` : "")
    ).join("\n");
  }
  if (diy) renderDiy(reduced || forced ? DIY.length : 0);

  /* ---------- In-view ---------- */
  const toggle = $("[data-toggle]");
  const io = new IntersectionObserver((entries) => {
    for (const e of entries) {
      if (!e.isIntersecting) continue;
      const el = e.target;
      el.classList.add("is-seen");
      io.unobserve(el);
      if (diy && el.contains(diy) && !reduced && !forced) {
        let n = 0;
        const id = setInterval(() => { renderDiy(++n); if (n >= DIY.length) clearInterval(id); }, 160);
      }
      if (toggle && el.contains(toggle)) setTimeout(() => toggle.classList.add("is-on"), reduced ? 0 : 900);
    }
  }, { rootMargin: "0px 0px -10% 0px", threshold: 0.05 });
  const entrances = $$("[data-inview], [data-reveal]");
  if (!reduced && !forced) {
    root.classList.add("js-reveal");
    const groups = new Map();
    entrances.forEach((el) => {
      const step = groups.get(el.parentElement) || 0;
      groups.set(el.parentElement, step + 1);
      if (step) el.style.setProperty("--stagger", Math.min(step, 5));
    });
  }
  if (forced) {
    entrances.forEach((el) => el.classList.add("is-seen"));
    toggle?.classList.add("is-on");
  } else entrances.forEach((el) => io.observe(el));

  /* ---------- Comparison labels for the stacked phone layout ---------- */
  function labelCompare() {
    const heads = $$(".compare thead th").map((th) => th.textContent.trim());
    $$(".compare tbody tr").forEach((tr) => $$("td", tr).forEach((td, i) => { td.dataset.label = heads[i + 1] || ""; }));
  }
  labelCompare();

  /* ---------- Copy buttons ---------- */
  $$("[data-copy]").forEach((btn) => btn.addEventListener("click", async () => {
    const label = $("[data-copy-label]", btn);
    try {
      await navigator.clipboard.writeText(btn.dataset.copy);
      label.textContent = t("ui.copied");
      btn.classList.add("is-done");
    } catch {
      label.textContent = t("ui.copyManual");
    }
    setTimeout(() => { label.textContent = t("ui.copy"); btn.classList.remove("is-done"); }, 1800);
  }));

  /* ---------- Tabs ---------- */
  const tabs = $$('[role="tab"]');
  function selectTab(tab) {
    tabs.forEach((x) => {
      const on = x === tab;
      x.setAttribute("aria-selected", String(on)); x.tabIndex = on ? 0 : -1;
      document.getElementById(x.getAttribute("aria-controls")).hidden = !on;
    });
  }
  tabs.forEach((tab, i) => {
    tab.addEventListener("click", () => selectTab(tab));
    tab.addEventListener("keydown", (e) => {
      if (e.key !== "ArrowRight" && e.key !== "ArrowLeft") return;
      const nx = tabs[(i + (e.key === "ArrowRight" ? 1 : tabs.length - 1)) % tabs.length];
      selectTab(nx); nx.focus();
    });
  });

  /* ---------- Menu bar replica ---------- */
  const desk = $("[data-desk]"), pop = $("[data-pop]");
  const P = { mode: "auto" };
  function setPop(mode) {
    if (!pop || !desk) return;
    P.mode = mode;
    pop.dataset.mode = mode;
    desk.dataset.mode = mode;
    const titleKey = mode === "off" ? "titleOff" : "titleAuto";
    const pillKey = mode === "auto" ? "pillAuto" : mode === "always" ? "pillAlways" : "pillOff";
    const noteKey = mode === "auto" ? "noteAuto" : mode === "always" ? "noteAlways" : "noteOff";
    const capKey = mode === "auto" ? "captionAuto" : mode === "always" ? "captionAlways" : "captionOff";
    const subKey = mode === "auto" ? "subAuto" : mode === "always" ? "subAlways" : "subOff";
    $("[data-pop-title]", pop).textContent = t("menu." + titleKey);
    $("[data-pop-sub]", pop).textContent = t("menu." + subKey);
    $("[data-pop-pill]", pop).textContent = t("menu." + pillKey);
    $("[data-pop-note]", pop).textContent = t("menu." + noteKey);
    $("[data-pop-caption]", desk).textContent = t("menu." + capKey);
    $$("[data-pop-mode]", pop).forEach((button) => button.setAttribute("aria-pressed", String(button.dataset.popMode === mode)));
  }
  if (desk && pop) {
    $$("[data-pop-mode]", pop).forEach((button) => button.addEventListener("click", () => setPop(button.dataset.popMode)));
    setPop("auto");
  }

  booted = true;
  applyLang(lang);
  labelCompare();
})();
