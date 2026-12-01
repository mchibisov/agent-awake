(() => {
  "use strict";
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const root = document.documentElement;
  const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const fine = matchMedia("(hover: hover) and (pointer: fine)").matches;
  const params = new URLSearchParams(location.search);
  const forced = params.get("scene");
  if (forced) root.classList.add("is-capture");
  const esc = (s) => s.replace(/[&<>]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;" })[c]);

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

  const agents = {
    claude: {
      name: "Claude Code", title: "claude · ~/shop-api",
      head: '<div class="t-head"><span class="l-acc">Claude Code</span><span class="l-dim">~/shop-api</span></div>',
      user: (s) => `<p class="l-user">&gt; ${esc(s)}</p>`,
      step: (s, c) => `<p class="${c || ""}">● ${esc(s)}</p>`,
      spin: '<p class="spin">· Работаю… <span class="l-dim">(esc)</span></p>',
      foot: '<div class="t-input">&gt; <span class="cur"></span></div><p class="t-foot">⏵⏵ auto mode on</p>',
      task: "Найди, почему падает экспорт счетов",
      steps: ["Читаю src/billing/export.ts", "Нашёл: дата в UTC, а отчёт ждёт МСК", "Правлю formatPeriod() и добавляю тест", "npm test"],
    },
    codex: {
      name: "Codex", title: "codex · ~/shop-api",
      head: '<p><b class="l-user">&gt;_ Codex</b> <span class="l-dim">~/shop-api</span></p><p class="l-dim">&nbsp;</p>',
      user: (s) => `<p class="t-band">› ${esc(s)}</p>`,
      step: (s, c) => `<p class="${c || ""}">• ${esc(s)}</p>`,
      spin: '<p class="l-dim"><span class="spin">•</span> Working…</p>',
      foot: '<p class="t-foot">› Ask Codex to do anything <span class="cur"></span></p>',
      task: "Переведи авторизацию на новые токены",
      steps: ["Смотрю app/auth/session.ts", "Меняю 6 файлов, старые токены оставляю", "apply_patch app/auth/session.ts +42 −17", "npm run typecheck"],
    },
    opencode: {
      name: "OpenCode", title: "opencode · ~/shop-api",
      head: '<p class="l-dim">New session</p>',
      user: (s) => `<p class="t-bar">${esc(s)}</p>`,
      step: (s, c) => `<p class="${c || ""}">${esc(s)}</p>`,
      spin: '<p class="l-dim"><span class="spin">■■■</span>□□□ esc interrupt</p>',
      foot: '<p class="t-foot"><span class="l-acc">Build</span> · OpenCode <span class="cur"></span></p>',
      task: "Обнови зависимости и почини сборку",
      steps: ["Читаю package.json: 38 пакетов устарели", "vite 5 → 6, правлю vite.config.ts", "Убираю устаревший плагин", "npm run build"],
    },
  };
  const agentOrder = ["codex", "claude", "opencode"];
  const scene = $("[data-scene]"), stage = $("[data-stage]", scene);
  const status = $("[data-status]", scene), lid = $("[data-lid-toggle]", scene), pause = $("[data-pause]", scene);
  const win = $("[data-win]", scene), title = $("[data-win-title]", win), workspace = $("[data-workspace]", win);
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

  function renderWorkspace(progress, result) {
    const agent = agents[S.agent];
    const content = `${S.agent}:${progress}:${result || ""}`;
    if (S.content === content) return;
    S.content = content;
    let output = agent.head + agent.user(agent.task);
    agent.steps.slice(0, progress).forEach((line, index) => {
      output += agent.step(line, index === 0 ? "l-dim" : "");
    });
    if (result === "ok") output += agent.step("Готово · тесты прошли", "win__success l-ok");
    else if (result === "fail") output += agent.step("Задача прервана", "win__failure l-fail");
    else if (progress >= 1) output += agent.spin;
    output += agent.foot;
    workspace.innerHTML = output;
  }

  function setState(state, progress = 4) {
    renderWorkspace(progress, state === "result" || state === "done" || state === "asleep" ? "ok" : state === "fail" ? "fail" : "");
    const name = agents[S.agent].name;
    const caption = {
      open: name + " работает",
      working: name + " работает · Mac не спит",
      done: "Задача готова · Mac скоро уснёт",
      asleep: "Задача готова · Mac уснул",
      result: "Готово · тесты прошли",
      dead: "Mac уснул · работа прервалась",
      fail: "Задача прервана",
    }[state];
    if (status.textContent !== caption) status.textContent = caption;
    if (S.state === state) return;
    S.state = state;
    scene.dataset.state = state;
    lid.setAttribute("aria-label", closedStates.includes(state) ? "Открыть крышку" : "Закрыть крышку");
  }

  function syncControls() {
    const agent = agents[S.agent];
    win.dataset.theme = S.agent;
    scene.dataset.agent = S.agent;
    title.textContent = agent.title;
    scene.dataset.mode = S.mode;
    modes.forEach((button) => button.setAttribute("aria-pressed", String(button.dataset.modeBtn === S.mode)));
    agentButtons.forEach((button) => button.setAttribute("aria-pressed", String(button.dataset.agentBtn === S.agent)));
  }

  function showTime() {
    const t = S.time, limits = timelines[S.mode];
    if (t < limits.close) setState("open", Math.min(4, Math.floor(t / 0.72)));
    else if (t >= limits.open) setState(S.mode === "on" ? "result" : "fail");
    else if (S.mode === "off") setState("dead");
    else if (t < limits.done) setState("working");
    else if (t < limits.sleep) setState("done");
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
  pause.addEventListener("click", () => {
    S.playing = !S.playing;
    pause.setAttribute("aria-pressed", String(!S.playing));
    pause.textContent = S.playing ? "Пауза" : "Продолжить";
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
      if (!S.agentPinned && S.mode === "on") S.agent = agentOrder[(agentOrder.indexOf(S.agent) + 1) % agentOrder.length];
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
    ['', "", "sudo pmset -a disablesleep 0  ", "# не забыть!!"],
    ['p', "$ ", "crontab -e"],
    ['', "", "*/5 * * * * ~/bin/check-agent.sh"],
    ['p', "$ ", "pmset -g | grep -i sleep"],
    ['w', "", " SleepDisabled  1"],
  ];
  function renderDiy(n) {
    diy.innerHTML = DIY.slice(0, n).map(([k, p, s, c]) => (p ? `<span class="p">${p}</span>` : "") + (k === "w" ? `<span class="w">${esc(s)}</span>` : esc(s)) + (c ? `<span class="c">${esc(c)}</span>` : "")).join("\n");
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
      if (el.contains(diy) && !reduced && !forced) { let n = 0; const id = setInterval(() => { renderDiy(++n); if (n >= DIY.length) clearInterval(id); }, 160); }
      if (el.contains(toggle)) setTimeout(() => toggle.classList.add("is-on"), reduced ? 0 : 900);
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
  const heads = $$(".compare thead th").map((th) => th.textContent.trim());
  $$(".compare tbody tr").forEach((tr) => $$("td", tr).forEach((td, i) => { td.dataset.label = heads[i + 1] || ""; }));

  /* ---------- Copy buttons ---------- */
  $$("[data-copy]").forEach((btn) => btn.addEventListener("click", async () => {
    const label = $("[data-copy-label]", btn);
    try { await navigator.clipboard.writeText(btn.dataset.copy); label.textContent = "Скопировано"; btn.classList.add("is-done"); }
    catch { label.textContent = "Выдели вручную"; }
    setTimeout(() => { label.textContent = "Скопировать"; btn.classList.remove("is-done"); }, 1800);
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
  const desk = $("[data-desk]");
  if (desk) {
    const st = $("[data-dm-status]", desk), rs = $("[data-dm-reason]", desk), cap = $("[data-dm-cap]", desk);
    const sub = $("[data-submenu]", desk), subBtn = $("[data-sub-toggle]", desk);
    const openSub = (open) => {
      sub.hidden = !open;
      subBtn.setAttribute("aria-expanded", String(open));
    };
    subBtn.addEventListener("click", () => openSub(sub.hidden));
    desk.addEventListener("keydown", (event) => {
      if (event.key === "Escape" && !sub.hidden) {
        event.preventDefault();
        openSub(false);
        subBtn.focus();
      }
    });
    const until = { "На 1 час": "до 00:41", "На 3 часа": "до 02:41", "До отключения": "до отключения" };
    $$("[data-mode-set]", desk).forEach((b) => b.addEventListener("click", () => {
      const mode = b.dataset.modeSet;
      desk.dataset.mode = mode;
      $$("[data-mode-set]", desk).forEach((x) => x.setAttribute("aria-pressed", String(x === b)));
      subBtn.classList.toggle("is-selected", mode === "force");
      subBtn.textContent = mode === "force" ? `Не спать вручную (${until[b.dataset.force]})` : "Не спать вручную";
      if (mode === "auto") { st.textContent = "Не спит, крышку можно закрыть"; rs.textContent = "Причина: работает: Claude"; cap.textContent = "Крышка закрыта. Агент работает, Mac не спит."; }
      if (mode === "pause") { st.textContent = "Сон разрешён (обычный режим)"; rs.textContent = "Причина: пауза"; cap.textContent = "Пауза. Закрытый Mac уснёт как обычно."; }
      if (mode === "force") {
        st.textContent = "Не спит, крышку можно закрыть";
        rs.textContent = "Причина: вручную";
        cap.textContent = "Ручной режим. Mac не спит даже без агента.";
        openSub(false);
        subBtn.focus();
      }
    }));
  }
})();
