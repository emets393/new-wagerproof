// Game-show sound for the TV. Everything is synthesized with Web Audio (no audio files to license), except an
// optional fight-song file: drop a recording you have the rights to at public/play/audio/victors.mp3 and it
// plays under every question instead of the drumline cadence.
let ctx: AudioContext | null = null;
let master: GainNode | null = null;
let muted = localStorage.getItem("mich-play-muted") === "1";

function ac() {
  if (!ctx) {
    ctx = new (window.AudioContext || (window as any).webkitAudioContext)();
    master = ctx.createGain();
    master.gain.value = muted ? 0 : 0.8;
    master.connect(ctx.destination);
  }
  if (ctx.state === "suspended") ctx.resume();
  return ctx;
}
/** Call from a click: browsers only allow sound after the page has been touched. */
export function unlockAudio() { ac(); }
export function isMuted() { return muted; }
export function setMuted(m: boolean) {
  muted = m;
  localStorage.setItem("mich-play-muted", m ? "1" : "0");
  if (master) master.gain.value = m ? 0 : 0.8;
  if (fightSong) fightSong.muted = m;
}

function noise(c: AudioContext, seconds: number) {
  const b = c.createBuffer(1, Math.max(1, Math.floor(c.sampleRate * seconds)), c.sampleRate);
  const d = b.getChannelData(0);
  for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1;
  const s = c.createBufferSource();
  s.buffer = b;
  return s;
}
function env(c: AudioContext, t: number, peak: number, attack: number, decay: number) {
  const g = c.createGain();
  g.gain.setValueAtTime(0.0001, t);
  g.gain.exponentialRampToValueAtTime(peak, t + attack);
  g.gain.exponentialRampToValueAtTime(0.0001, t + attack + decay);
  g.connect(master!);
  return g;
}
function tone(freq: number, t: number, dur: number, type: OscillatorType = "triangle", peak = 0.25) {
  const c = ac();
  const o = c.createOscillator();
  o.type = type; o.frequency.setValueAtTime(freq, t);
  o.connect(env(c, t, peak, 0.01, dur));
  o.start(t); o.stop(t + dur + 0.05);
}
function snare(t: number, peak = 0.35) {
  const c = ac();
  const n = noise(c, 0.2);
  const f = c.createBiquadFilter(); f.type = "bandpass"; f.frequency.value = 1900; f.Q.value = 0.8;
  n.connect(f); f.connect(env(c, t, peak, 0.002, 0.13)); n.start(t);
  const o = c.createOscillator(); o.type = "triangle"; o.frequency.setValueAtTime(220, t);
  o.connect(env(c, t, peak * 0.5, 0.002, 0.08)); o.start(t); o.stop(t + 0.12);
}
function kick(t: number, peak = 0.7) {
  const c = ac();
  const o = c.createOscillator(); o.type = "sine";
  o.frequency.setValueAtTime(110, t); o.frequency.exponentialRampToValueAtTime(42, t + 0.18);
  o.connect(env(c, t, peak, 0.004, 0.32)); o.start(t); o.stop(t + 0.4);
}
function cymbal(t: number, dur = 1.2, peak = 0.18) {
  const c = ac();
  const n = noise(c, dur);
  const f = c.createBiquadFilter(); f.type = "highpass"; f.frequency.value = 6500;
  n.connect(f); f.connect(env(c, t, peak, 0.003, dur)); n.start(t);
}
function brass(freq: number, t: number, dur: number, peak = 0.12) {
  const c = ac();
  const f = c.createBiquadFilter(); f.type = "lowpass"; f.Q.value = 4;
  f.frequency.setValueAtTime(600, t); f.frequency.linearRampToValueAtTime(2600, t + 0.06);
  f.frequency.exponentialRampToValueAtTime(900, t + dur);
  f.connect(env(c, t, peak, 0.02, dur));
  for (const det of [-6, 6]) {
    const o = c.createOscillator(); o.type = "sawtooth"; o.frequency.value = freq; o.detune.value = det;
    o.connect(f); o.start(t); o.stop(t + dur + 0.1);
  }
}

export const sfx = {
  tick(urgent = false) { const t = ac().currentTime; tone(urgent ? 1320 : 990, t, 0.06, "square", urgent ? 0.12 : 0.06); },
  lock() { const t = ac().currentTime; tone(660, t, 0.08, "triangle", 0.2); tone(990, t + 0.06, 0.1, "triangle", 0.2); },
  join() { const t = ac().currentTime; [523, 659, 784].forEach((f, i) => tone(f, t + i * 0.06, 0.12, "triangle", 0.18)); },
  correct() { const t = ac().currentTime; [523, 659, 784, 1047].forEach((f, i) => brass(f, t + i * 0.08, 0.35, 0.1)); cymbal(t + 0.3, 0.8); },
  wrong() { const t = ac().currentTime; brass(155, t, 0.5, 0.16); brass(147, t + 0.02, 0.5, 0.12); },
  reveal() {
    const c = ac(); const t = c.currentTime;
    for (let i = 0; i < 10; i++) snare(t + i * 0.045, 0.12 + i * 0.02);
    kick(t + 0.5); cymbal(t + 0.5, 1.6, 0.22);
    [392, 523, 659].forEach((f) => brass(f, t + 0.5, 0.7, 0.08));
  },
  whoosh() {
    const c = ac(); const t = c.currentTime; const n = noise(c, 0.6);
    const f = c.createBiquadFilter(); f.type = "bandpass"; f.Q.value = 1.2;
    f.frequency.setValueAtTime(300, t); f.frequency.exponentialRampToValueAtTime(5000, t + 0.5);
    n.connect(f); f.connect(env(c, t, 0.3, 0.05, 0.5)); n.start(t);
  },
  fanfare() {
    const t = ac().currentTime;
    const notes = [[392, 0], [523, 0.18], [659, 0.36], [784, 0.54], [659, 0.9], [784, 1.08]] as const;
    notes.forEach(([f, d]) => brass(f, t + d, d >= 0.9 ? 0.9 : 0.22, 0.12));
    [0, 0.54, 1.08].forEach((d) => { kick(t + d); cymbal(t + d, 1.2); });
  },
};

// ── Question music ──────────────────────────────────────────────────────────────────────────────
let fightSong: HTMLAudioElement | null = null;
let fightSongChecked: Promise<boolean> | null = null;
function hasFightSong() {
  // the dev server and Netlify answer a missing file with index.html, so check the content type, not the status
  fightSongChecked ??= fetch("/play/audio/victors.mp3", { method: "HEAD" })
    .then((r) => r.ok && (r.headers.get("content-type") || "").startsWith("audio"))
    .catch(() => false);
  return fightSongChecked;
}
let cadenceTimer: number | null = null;
let nextBeat = 0, step = 0;
// An original 16-step marching cadence: kick on the downbeats, snare rolls and accents, a brass hit every bar.
const SNARE = [1, 0, 1, 1, 0, 1, 1, 0, 1, 0, 1, 1, 1, 1, 1, 1];
const KICK  = [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 1, 0];
const RIFF: Record<number, number> = { 0: 392, 6: 466, 8: 523, 12: 587, 14: 523 };

export async function startMusic() {
  stopMusic();
  if (await hasFightSong()) {
    fightSong ??= Object.assign(new Audio("/play/audio/victors.mp3"), { loop: true, volume: 0.55 });
    fightSong.muted = muted; fightSong.currentTime = 0;
    fightSong.play().catch(() => undefined);
    return;
  }
  const c = ac();
  const sixteenth = 60 / 128 / 4;
  nextBeat = c.currentTime + 0.05; step = 0;
  cadenceTimer = window.setInterval(() => {
    while (nextBeat < c.currentTime + 0.15) {
      const s = step % 16, bar = Math.floor(step / 16);
      if (SNARE[s]) snare(nextBeat, s % 4 === 0 ? 0.22 : 0.1);
      if (KICK[s]) kick(nextBeat, 0.4);
      if (bar % 2 === 0 && RIFF[s]) brass(RIFF[s], nextBeat, 0.18, 0.05);
      if (s === 0 && bar % 4 === 0) cymbal(nextBeat, 0.9, 0.08);
      nextBeat += sixteenth; step++;
    }
  }, 40);
}
export function stopMusic() {
  if (cadenceTimer) { clearInterval(cadenceTimer); cadenceTimer = null; }
  if (fightSong) fightSong.pause();
}
