import { expressions } from "./agentExpressions";
import { headPaths, livePose } from "./agentHeadGeometry";
const profile = "/agent-tour/profile.webp";
const clamp = (v: number) => Math.max(0, Math.min(1, v)),
  ease = (x: number, a = 0, b = 1) => {
    const r = clamp((x - a) / (b - a));
    return r * r * (3 - 2 * r);
  },
  mix = (a, b, u) => a + (b - a) * u,
  hold = (x, a, b, w) => ease(x, a, a + w) - ease(x, b, b + w);

export function mountAgentDemo(
  root: ShadowRoot,
  onPhase: (phase: number) => void,
) {
  const $ = <T extends Element = HTMLElement>(selector: string) =>
    root.querySelector<T>(selector)!;
  const all = <T extends Element = HTMLElement>(selector: string) =>
    Array.from(root.querySelectorAll<T>(selector));
  const { study, celebrate } = expressions(root);
  const stage = $(".stage"),
    actor = $(".actor"),
    identity = $(".identity"),
    note = $<HTMLTextAreaElement>("#instruction"),
    setup = $(".setup"),
    research = $(".research"),
    picks = $(".picks"),
    canvas = $<HTMLCanvasElement>("canvas"),
    ctx = canvas.getContext("2d")!,
    hand = $(".hand"),
    carry = $(".carry"),
    create = $(".create");
  $<HTMLImageElement>(".leagues img").src = profile;
  // Render the original iOS agent's Picks tab in independently revealed rows.
  const cut = [496, 605, 695, 787, 887];
  for (let k = 0; k < 4; k++) {
    const slice = document.createElement("div"),
      img = new Image();
    slice.className = "slice";
    slice.style.aspectRatio = "450/" + (cut[k + 1] - cut[k]);
    img.src = profile;
    img.alt = "";
    img.style.top = (-100 * cut[k]) / (cut[k + 1] - cut[k]) + "%";
    slice.append(img);
    picks.append(slice);
  }
  const slices = all(".slice");
  const sliders = [
    {
      name: "Risk Tolerance",
      words: [
        "Very Safe",
        "Conservative",
        "Balanced",
        "Aggressive",
        "High Risk",
      ],
      initial: 2,
      target: 3,
    },
    {
      name: "Underdog Lean",
      words: [
        "Chalk Only",
        "Prefer Favs",
        "Balanced",
        "Prefer Dogs",
        "Dogs Only",
      ],
      initial: 3,
      target: 1,
    },
  ];
  $("#settings").innerHTML = sliders
    .map(
      (s, j) =>
        `<div class="tune"><label class="label" for="r${j}">${s.name}<output></output></label><div class="track"><div class="bar"><div class="fill"></div><div class="knob"></div></div><input id="r${j}" type="range" min="0" max="4" step="1" aria-label="${s.name}"></div><div class="legend">${s.words.map((w) => `<button>${w.replace(" ", "<br>")}</button>`).join("")}</div></div>`,
    )
    .join("");
  const tunes = all(".tune"),
    knobs = all(".knob"),
    ranges = all<HTMLInputElement>("input"),
    outs = all<HTMLOutputElement>("output");
  const custom = [-1, -1];
  let myNote: string | null = null;
  const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
  let paused = reduced,
    t = reduced ? 7.85 : 0,
    last = 0,
    phase = -1,
    autoHold = 0,
    drag = false;
  let manual: { j: number; at: number; label: string } | null = null;
  const message = "Skip games if the starting QB is questionable.";
  const keys = [0, 9.6, 16.9, 23.1];
  let w: number,
    h: number,
    small: boolean,
    dpr: number,
    vars: { ax: number; ay: number; ix: number; iy: number };
  function layout() {
    w = stage.clientWidth;
    h = stage.clientHeight;
    small = w <= 625;
    dpr = Math.min(devicePixelRatio, 2);
    canvas.width = w * dpr;
    canvas.height = h * dpr;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    vars = {
      ax: w * (small ? 0.747 : 0.761),
      ay: small ? w * 0.202 : h * 0.388,
      ix: w * (small ? 0.286 : 0.761),
      iy: small ? w * 0.205 : h * 0.751,
    };
  }
  const show = (el, a, dx = 0, dy = 0) => {
    el.style.visibility = a < 0.001 ? "hidden" : "visible";
    el.style.opacity = String(clamp(a));
    el.style.translate = dx + "px " + dy + "px";
  };
  const center = (el) => {
    const b = el.getBoundingClientRect(),
      s = stage.getBoundingClientRect();
    return [b.left - s.left + b.width / 2, b.top - s.top + b.height / 2];
  };
  const place = (el, x, y, scale = 1) => {
    el.style.left = x + "px";
    el.style.top = y + "px";
    el.style.transform = "translate(-50%,-50%) scale(" + scale + ")";
  };
  function seek(n: number) {
    t = paused ? [7.86, 13.8, 20][n] : [0, 10.25, 17.36][n];
    autoHold = 0;
    manual = null;
    draw();
  }
  function override(j, v) {
    custom[j] = v;
    autoHold = performance.now() + 1450;
    manual = { j, at: performance.now(), label: sliders[j].words[v] };
    if (t > 8.1) t = 7.81;
    if (paused) manual = null;
    draw();
  }
  ranges.forEach((input, j) => {
    input.oninput = () => override(j, +input.value);
    input.onpointerdown = () => {
      drag = true;
    };
    input.onchange = () => {
      drag = false;
    };
    tunes[j]
      .querySelectorAll("button")
      .forEach((btn, i) => (btn.onclick = () => override(j, i)));
  });
  const release = () => {
    drag = false;
  };
  window.addEventListener("pointerup", release);
  window.addEventListener("pointercancel", release);
  note.onfocus = () => {
    myNote = note.value;
    if (t > 8.1) t = 7.8;
  };
  note.oninput = () => {
    myNote = note.value;
    $("#n").textContent = note.value.length + "/300";
  };
  note.onblur = () => {
    if (!paused && myNote != null) {
      manual = { j: 2, at: performance.now(), label: "Rule saved" };
      autoHold = performance.now() + 1200;
    }
  };
  create.onclick = () => {
    if (paused) {
      seek(1);
      return;
    }
    t = 8.54;
    autoHold = 0;
    manual = null;
  };
  function setSlider(j, v) {
    const value = Math.round(v);
    tunes[j].style.setProperty("--v", v * 25 + "%");
    if (outs[j].value === sliders[j].words[value]) return;
    const word = sliders[j].words[value];
    outs[j].value = word;
    ranges[j].value = String(value);
    ranges[j].setAttribute("aria-valuetext", word);
    tunes[j]
      .querySelectorAll("button")
      .forEach((btn, i) =>
        btn.setAttribute("aria-pressed", String(i === value)),
      );
  }
  const games = [
    "BOS @ MIA",
    "LAD @ SD",
    "BUF @ KC",
    "NYK @ CLE",
    "CHI @ IND",
    "DEN @ LAL",
    "PHX @ DAL",
    "KC @ DEN",
    "ATL @ NYM",
    "NYY @ BOS",
    "DAL @ PHI",
    "SF @ SEA",
    "MIL @ DET",
    "HOU @ MIN",
    "TOR @ TB",
    "SEA @ TEX",
  ];
  const baseball = [1, 8, 9, 14, 15],
    football = [2, 7, 10, 11];
  // Synthesize only the illustrative rows that scroll into view.
  function sampleRow(i: number) {
    let seed = (i + 1220) * 997;
    const rand = () => (seed = (seed * 16807) % 2147483647) / 2147483647,
      plus = (n) => (n > 0 ? "+" : "") + String(n).replace("-", "−");
    const ix = Math.floor(rand() * games.length),
      m = Math.floor(rand() * 3);
    if (i % 251 === 27) return ["LAD @ SD", "ML", "+115", "54%"];
    if (i % 251 === 126) return ["BUF @ KC", "Total", "47.5", "50.2"];
    if (i % 251 === 238) return ["BOS @ MIA", "Spread", "−3.5", "−5.3"];
    if (m === 0) {
      const odds = Math.floor(rand() * 120) + 102;
      return [
        games[ix],
        "ML",
        plus(rand() > 0.5 ? odds : -odds),
        Math.floor(35 + rand() * 34) + "%",
      ];
    }
    if (m === 1) {
      const line =
        Math.floor(
          baseball.includes(ix)
            ? 7 + rand() * 3
            : football.includes(ix)
              ? 38 + rand() * 13
              : 208 + rand() * 29,
        ) + 0.5;
      return [
        games[ix],
        "Total",
        line,
        (line + (rand() - 0.5) * (baseball.includes(ix) ? 1.4 : 8)).toFixed(1),
      ];
    }
    const line =
      (baseball.includes(ix) ? 1.5 : Math.floor(rand() * 10) + 0.5) *
      (rand() > 0.5 ? 1 : -1);
    return [
      games[ix],
      "Spread",
      plus(line),
      plus(
        (line + (rand() - 0.5) * (baseball.includes(ix) ? 1 : 6)).toFixed(1),
      ),
    ];
  }
  const belt = $(".belt");
  for (let i = 0; i < 13; i++) {
    const item = document.createElement("div");
    item.className = "record";
    item.innerHTML = "<b></b><span></span><span></span><span></span>";
    belt.append(item);
  }
  const records = all(".record");
  let batch = -1;
  function scan(time) {
    const part = Math.min(2, Math.max(0, Math.floor((time - 9.84) / 2.22))),
      local = time - 9.84 - 2.22 * part;
    const u = (part + ease(local, 0, 1.42)) / 3,
      n = Math.min(12480, Math.round(u * 12480)),
      scroll = u * 120,
      idx = Math.floor(scroll);
    const hot = local >= 1.4;
    research.classList.toggle("target", hot);
    $(".meter strong").textContent = n.toLocaleString("en-US");

    $(".reading span").textContent = (
      hot
        ? [
            "Dodgers win probability · 54%",
            "Model total · 2.7 points above the line",
            "Celtics · 1.8 points of spread value",
          ]
        : [
            "Comparing moneyline prices",
            "Checking totals against projections",
            "Measuring spread differences",
          ]
    )[part];
    if (idx !== batch) {
      batch = idx;
      records.forEach((row, k) => {
        const rowIndex = Math.max(
          0,
          Math.min(12479, Math.round((idx / 120) * 12480) + k - 6),
        );
        const screenRow = idx + k - 6;
        const values =
          screenRow === 40
            ? ["LAD @ SD", "ML", "+115", "54%"]
            : screenRow === 80
              ? ["BUF @ KC", "Total", "47.5", "50.2"]
              : screenRow === 120
                ? ["BOS @ MIA", "Spread", "−3.5", "−5.3"]
                : sampleRow(rowIndex);
        values.forEach((v, c) => (row.children[c].textContent = String(v)));
      });
    }
    const pitch = records[0].getBoundingClientRect().height;
    belt.style.transform =
      "translateY(" +
      ($(".table").clientHeight / 2 - pitch * (6.5 + scroll - idx)) +
      "px)";
    records.forEach((row, i) =>
      row.classList.toggle("active", i === 6 + Math.round(scroll - idx)),
    );
  }
  function ribbon(x, y, X, Y, f, label, read = false) {
    const bend = read
      ? h * 0.036
      : small
        ? -w * 0.092
        : y > Y + h * 0.18
          ? h * 0.082
          : -h * 0.1;
    function at(s) {
      return [
        mix(x, X, s) + (small && !read ? bend * Math.sin(s * Math.PI) : 0),
        mix(y, Y, s) + (small && !read ? 0 : bend * Math.sin(s * Math.PI)),
      ];
    }
    const [nx, ny] = at(f);
    if (!read) {
      carry.textContent = label;
      show(carry, hold(f, 0, 0.73, 0.18));
      const pad = carry.offsetWidth * 0.52 + 6;
      place(
        carry,
        Math.min(w - pad, Math.max(pad, nx)),
        ny,
        0.8 + 0.2 * ease(f, 0, 0.27) - 0.68 * ease(f, 0.62, 0.95),
      );
    }
    ctx.save();
    for (let k = 0; k < 25; k++) {
      const v = clamp(f - k * 0.014);
      if (v === 0 || v > 0.845) continue;
      const [a, b] = at(v),
        size = (1 - k / 25) * Math.min(3.2, w / 210);
      ctx.globalAlpha = (1 - k / 26) * clamp((1 - f) * 5);
      ctx.fillStyle = k < 4 ? "#c9eaff" : "#569eff";
      ctx.beginPath();
      ctx.arc(
        a + Math.sin(k * 41) * k * 0.29,
        b + Math.cos(k * 21.25) * k * 0.33,
        size,
        0,
        7,
      );
      ctx.fill();
    }
    ctx.restore();
  }
  function ripple(x, y, v) {
    if (v <= 0 || v >= 1) return;
    ctx.save();
    const size = w * (small ? 0.34 : 0.31);
    for (let j = 0; j < 2; j++) {
      const a = clamp(v * 1.25 - j * 0.22);
      if (a < 0.005) continue;
      ctx.strokeStyle = "rgba(83,155,255," + 0.52 * (1 - a) ** 2 + ")";
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.arc(x, y, size * (0.37 + 0.43 * ease(a)), 0, Math.PI * 2);
      ctx.stroke();
    }
    for (let j = 0; j < 16; j++) {
      const a = j * 2.4,
        r =
          size * (0.33 + (0.22 + 0.11 * Math.sin(j * 25)) * (1 - (1 - v) ** 3));
      ctx.fillStyle = "rgba(103,170,255," + (1 - v) * 0.85 + ")";
      ctx.beginPath();
      ctx.arc(
        x + r * Math.cos(a),
        y + r * Math.sin(a),
        0.012 * size * (1 - v),
        0,
        7,
      );
      ctx.fill();
    }
    ctx.restore();
  }

  function draw(now = performance.now()) {
    const mode = t < keys[1] ? 0 : t < keys[2] ? 1 : 2;
    if (phase !== mode) {
      phase = mode;
      onPhase(mode);
    }
    const swap = ease(t, 8.92, 10.25),
      reset = ease(t, 21.96, 23.1),
      across = swap - reset;
    const { ax, ay, ix, iy } = vars;
    const hop = Math.sin(Math.PI * across);
    const x = mix(ax, w - ax, across),
      y = ay - hop * (small ? 0.039 * w : h * 0.154);
    const focus = 1 - ease(t, 8.8, 9.59) + ease(t, 22.77, 23.1),
      reading = hold(t, 9.73, 16.52, 0.54),
      display = hold(t, 16.89, 21.87, 0.54);
    show(setup, focus, -(1 - focus) * 0.19 * w);
    show(
      research,
      reading,
      (1 - ease(t, 9.73, 10.28)) * 0.19 * w,
      -ease(t, 16.52, 17.12) * 22,
    );
    show(picks, display, 0, (1 - display) * 20);
    show(identity, 1 - hold(t, 8.66, 10.02, 0.44) - hold(t, 21.83, 22.79, 0.3));
    place(identity, mix(ix, w - ix, across), iy);
    if (reading > 0) scan(t);
    else if (mode === 2) $(".meter strong").textContent = "12,480";
    if (display > 0)
      slices.forEach((slice, i) => {
        const a = ease(t, 16.89 + 0.26 * i, 17.31 + 0.26 * i);
        show(slice, a, 0, 16 * (1 - a));
      });
    const beat = t < 2.58 ? 0 : t < 4.95 ? 1 : 2;
    const from = [0.65, 2.83, 5.1],
      at = [1.28, 3.5, 6.95];
    ctx.clearRect(0, 0, w, h);
    const cue = manual && now - manual.at < 1450 && t < 8.6 ? manual : null;
    const j = cue ? cue.j : beat,
      dt = cue ? (now - cue.at) / 1000 : t - at[j];
    const transfer = ease(dt, 0.01, 0.97);
    let acc = ease(dt, 0.59, 0.77) - ease(dt, 0.78, 0.94),
      jump = hold(dt, 0.77, 1.0, 0.23);
    if (paused && !cue) {
      acc = jump = 0;
    }
    if (focus > 0) {
      sliders.forEach(({ initial, target }, i) => {
        const amount = t > 22 ? 0 : ease(t, from[i], at[i] - 0.12);
        setSlider(
          i,
          custom[i] !== -1 ? custom[i] : mix(initial, target, amount),
        );
        tunes[i].classList.toggle("hot", j === i && dt < 0.7);
      });
      const noteText =
        myNote ??
        (t > 22 ? "" : message).slice(
          0,
          Math.floor(message.length * clamp((t - 4.98) / 1.87)),
        );
      if (root.activeElement !== note) note.value = noteText;
      $("#n").textContent = note.value.length + "/300";
      $(".note").classList.toggle("hot", t > 4.91 && t < 7.1);
      create.style.transform =
        "scale(" + (1 - 0.04 * hold(t, 8.34, 8.58, 0.12)) + ")";
    }
    show(hand, 0);
    show(carry, 0);
    if (focus > 0.95 && t < 9.4) {
      if (!cue && root.activeElement !== note && !drag) {
        const s = t > 8 ? 2 : beat;
        if (s < 2 || t > 8) {
          const target = s === 2 ? create : knobs[s],
            u = s === 2 ? t - 8.08 : t - from[s];
          const [hx, hy] = center(target);
          const seen = hold(u, -0.28, 0.62, 0.18);
          show(hand, seen);
          place(
            hand,
            hx + (s === 2 ? w * 0.13 : 0) + 8 * (1 - seen),
            hy + (1 - seen) * 12,
            1 - 0.22 * hold(u, -0.09, 0.52, 0.14),
          );
        }
      }
      if (dt > 0 && dt < 0.94) {
        const el = j === 2 ? note : outs[j],
          b = el.getBoundingClientRect(),
          s = stage.getBoundingClientRect();
        const sy = b.top - s.top + b.height * (j === 2 ? 0.28 : 0.52),
          sx = b.right - s.left - (j === 2 ? 65 : b.width * 0.5);
        const word =
          cue?.label ??
          (j === 2
            ? myNote != null
              ? "Rule saved"
              : "Skip uncertain QBs"
            : outs[j].value);
        ribbon(sx, sy, x, y, transfer, word);
      }
      ripple(x, y, (dt - 0.62) / 0.85);
    }
    if (reading > 0.95) {
      const box = $(".beam").getBoundingClientRect(),
        base = stage.getBoundingClientRect();
      for (let i = 0; i < 2; i++)
        ribbon(
          box.left - base.left + (small ? w * 0.49 : 0),
          box.top - base.top + box.height * 0.5,
          x,
          y,
          (t * 1.32 + i * 0.5) % 1,
          "",
          true,
        );
    }
    const a = livePose("rest", t, 0);
    if (t > 16.7) {
      a.yaw = 35 + Math.sin(t * 2.2) * 3;
      a.pitch = -15 + Math.cos(t * 2.3) * 2;
      a.roll = -19 + Math.cos(t * 3) * 2;
      a.blink = hold(t, 19.72, 19.84, 0.091);
    }
    const evalLook = ease(t, 0.31, 0.97) - ease(t, 7.98, 8.69),
      q = ((t + 1.56 - 9.36) % 1.56) / 1.56,
      track = ease(q, 0, 0.72) - ease(q, 0.76, 1);
    const targetPitch = small ? 22 : mix(-20, 22, clamp((t - 1) / 5.6));
    const pose = {
      ...a,
      yaw: mix(a.yaw, -30 + Math.sin(t * 4) * 4, evalLook),
      pitch: mix(a.pitch, targetPitch, evalLook),
      roll: mix(a.roll, 12 + Math.cos(t * 3) * 4, evalLook),
    };
    const read = hold(t, 9.38, 16.68, 0.76);
    pose.yaw = mix(pose.yaw, small ? -26 + 52 * track : 10 + 29 * track, read);
    pose.pitch = mix(pose.pitch, small ? 13 + 7 * track : 7 * track - 3, read);
    pose.roll = mix(pose.roll, -8 + 15 * track, read);
    pose.smile = 0.92 * jump;
    pose.yaw += 13 * jump - 8 * acc;
    pose.scaleX = 1 + acc * 0.08 - jump * 0.055;
    pose.scaleY = 1 - acc * 0.105 + jump * 0.09;
    pose.eyeHeight = 22 + acc * 4;
    pose.y = (a.y || 0) - jump * 6 + acc * 2;
    pose.roll -= 15 * hop;
    pose.blink = Math.max(a.blink ?? 0, acc * 0.74);
    pose.blinkRight = pose.blink;
    if (t > 20.3) {
      const rest = ease(t, 20.3, 21.6);
      pose.yaw = mix(pose.yaw, 35, rest);
      pose.pitch = mix(pose.pitch, -15, rest);
      pose.roll = mix(pose.roll, -19, rest);
    }
    celebrate(pose, t, small);
    study(pose, t);
    const morphs = [7, 3, 1, 7],
      start = at[beat] + 0.53,
      u = ease(t, start, start + 0.63);
    const paths = headPaths(morphs[beat], pose, {
      to: morphs[beat + 1],
      amount: u,
    });
    $("#head").setAttribute("d", paths.body);
    $("#eyes").setAttribute("d", paths.eyes);
    place(actor, x, y, 1 + 0.055 * hop);
  }
  let request = 0,
    onscreen = false;
  function schedule() {
    if (!request && onscreen && (!paused || manual))
      request = requestAnimationFrame(frame);
  }
  function frame(now: number) {
    request = 0;
    if (now - last > 16) {
      const delta = Math.min(0.07, (now - last) / 1000);
      if (!paused && !drag && root.activeElement !== note && now > autoHold) {
        t += delta;
        if (t >= keys[3]) {
          t = 0;
          manual = null;
        }
      }
      if (!paused || manual) {
        draw(now);
        if (manual && now - manual.at > 1490) manual = null;
      }
      last = now;
    }
    schedule();
  }
  layout();
  draw();
  const resize = new ResizeObserver(() => {
    layout();
    draw();
  });
  resize.observe(stage);
  const visibility = new IntersectionObserver(
    ([entry]) => {
      onscreen = entry.isIntersecting;
      last = performance.now();
      schedule();
    },
    { threshold: 0.15 },
  );
  visibility.observe(stage);
  return {
    seek,
    setPaused(value: boolean) {
      paused = value;
      draw();
      schedule();
    },
    destroy() {
      window.removeEventListener("pointerup", release);
      window.removeEventListener("pointercancel", release);
      resize.disconnect();
      visibility.disconnect();
      cancelAnimationFrame(request);
    },
  };
}
