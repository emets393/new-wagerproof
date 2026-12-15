// The TV. Shows everything and drives the game: it closes a question when the server deadline passes (the
// server pulls the deadline in when every connected phone has locked in), plays the round videos, advances
// after reveals, and auto-picks a game if the picker stalls. Scoring and the clock stay on the server.
import { useEffect, useMemo, useRef, useState } from "react";
import { motion, AnimatePresence } from "motion/react";
import QRCode from "react-qr-code";
import Lottie from "lottie-react";
import { Volume2, VolumeX, SkipForward } from "lucide-react";
import { api, clearHost, hostSession, type GameType, type HostSession } from "./api";
import { useCountdown, useElapsed, useLobby, useServerClock } from "./useLobby";
import { GAMES, VIDEOS, gameMeta } from "./games";
import { Avatar, Backdrop, Brand, Leaderboard, TimerRing } from "./components/ui";
import { QuestionStage, RevealStage, RulesStage } from "./components/tv";
import GamePicker from "./components/GamePicker";
import { isMuted, setMuted, sfx, startMusic, stopMusic, unlockAudio } from "./sound";
import { callCount, storeFolder } from "./callAudio";

const YEARS = Array.from({ length: 2025 - 1986 + 1 }, (_, i) => 1986 + i);
const REVEAL_SECONDS = 12;
const CALL_REVEAL_SECONDS = 18;   // Hear the Call replays the clean clip (up to 15 s) at the reveal

export default function HostScreen() {
  const [session, setSession] = useState<HostSession | null>(() => hostSession());
  const { lobby, players, ranked, answers, missing } = useLobby(session?.lobbyId);
  const offset = useServerClock();
  const [err, setErr] = useState<string | null>(null);
  const [muted, setMute] = useState(isMuted());
  const done = useRef(new Set<string>());
  // Hear the Call clips stored on this laptop; the server is told so pickers can choose the game
  const [clips, setClips] = useState(0);
  useEffect(() => { callCount().then(setClips); }, []);
  useEffect(() => {
    if (session && lobby && lobby.calls_ready !== clips > 0) api.setCalls(session, clips > 0).catch(() => undefined);
  }, [session?.lobbyId, lobby?.calls_ready, clips]);
  // one-shot guards above: each action fires once per phase instance

  useEffect(() => { if (missing) { clearHost(); setSession(null); } }, [missing]);
  const run = async (key: string, fn: () => Promise<unknown>) => {
    if (done.current.has(key)) return;
    done.current.add(key);
    try { await fn(); setErr(null); } catch (e: any) { done.current.delete(key); setErr(e.message); }
  };

  const paused = !!lobby?.paused_at;
  const msLeft = useCountdown(lobby?.phase_ends_at, offset, lobby?.paused_at);
  const elapsed = useElapsed(lobby?.phase_started_at, offset, lobby?.paused_at);
  const phaseKey = lobby ? `${lobby.phase}:${lobby.round}:${lobby.q_index}` : "";

  // ── phase side effects ──
  useEffect(() => {
    if (!lobby) return;
    if (lobby.phase === "reveal") sfx.reveal();
    if (lobby.phase === "finished") sfx.fanfare();
    if (lobby.phase === "pick") sfx.whoosh();
  }, [phaseKey]);
  useEffect(() => {
    // no music under a broadcast call
    if (lobby?.phase === "question" && !paused && lobby.question?.game_type !== "hear_the_call") startMusic();
    else stopMusic();
  }, [phaseKey, paused]);
  useEffect(() => () => stopMusic(), []);

  // join chime
  const lastCount = useRef(0);
  useEffect(() => {
    if (players.length > lastCount.current && lastCount.current > 0) sfx.join();
    lastCount.current = players.length;
  }, [players.length]);

  // countdown ticks in the last five seconds of a question
  const secs = Math.ceil(msLeft / 1000);
  const lastTick = useRef(-1);
  useEffect(() => {
    if (lobby?.phase !== "question" || secs > 5 || secs <= 0 || secs === lastTick.current) return;
    lastTick.current = secs;
    sfx.tick(secs <= 3);
  }, [secs, lobby?.phase]);

  // close the question at the deadline (or right away when everyone locked in)
  useEffect(() => {
    if (!lobby || !session || paused || lobby.phase !== "question" || !lobby.phase_ends_at) return;
    if (msLeft <= 0) run(`close:${phaseKey}`, () => api.close(session));
  }, [msLeft, phaseKey]);

  // picker ran out of time: the TV picks something different from the last game
  useEffect(() => {
    if (!lobby || !session || paused || lobby.phase !== "pick" || msLeft > 0 || !lobby.phase_ends_at) return;
    const pool = GAMES.filter((g) => g.id !== lobby.game_type && (g.id !== "hear_the_call" || lobby.calls_ready));
    const g = lobby.pick_preview ?? pool[Math.floor(Math.random() * pool.length)].id;
    run(`autopick:${phaseKey}`, () => api.pickAsHost(session, g));
  }, [msLeft, phaseKey]);

  // after a reveal, move on by itself
  const revealFor = lobby?.question?.game_type === "hear_the_call" ? CALL_REVEAL_SECONDS : REVEAL_SECONDS;
  const revealLeft = Math.max(0, revealFor - Math.floor(elapsed));
  useEffect(() => {
    if (!lobby || !session || paused || lobby.phase !== "reveal" || revealLeft > 0) return;
    run(`advance:${phaseKey}`, () => api.advance(session));
  }, [revealLeft, phaseKey]);

  const answeredCount = answers.filter((a) => a.is_final).length;
  const connected = players.filter((p) => Date.now() - new Date(p.last_seen).getTime() < 20000).length;
  const lastPoints = useMemo(() => Object.fromEntries((lobby?.reveal?.results || []).map((r: any) => [r.player_id, r.points])), [lobby?.reveal]);

  if (!session || !lobby) return <Setup onCreated={setSession} />;

  const meta = gameMeta(lobby.game_type);
  const picker = players.find((p) => p.id === lobby.picker_id);
  const host = players.find((p) => p.id === lobby.host_player_id);
  const topBar = (
    <div className="relative z-10 flex h-[100px] items-center justify-between px-10 pt-3">
      <Brand size="sm" />
      {lobby.phase === "pick" && (
        <div className="text-center">
          <div className="play-label text-[color:var(--maize)] text-xs">Round {lobby.round} · new game</div>
          <div className="play-display text-3xl flex items-center gap-3 justify-center">
            {picker ? <><Avatar p={picker} size={36} /> {picker.nickname} is picking
              <span className="text-white/50 text-2xl">{Math.max(0, Math.ceil(msLeft / 1000))}s</span></>
              : host ? <><Avatar p={host} size={36} /> {host.nickname} picks the first game</> : "Pick the first game"}
          </div>
        </div>
      )}
      {lobby.round > 0 && !["finished", "pick"].includes(lobby.phase) && (
        <div className="text-center">
          <div className="play-label text-[color:var(--maize)] text-xs">{meta.title}</div>
          <div className="play-display text-2xl">Round {lobby.round} <span className="text-white/40">/ 10</span>
            {lobby.q_index > 0 && <span className="text-white/60"> · Q{lobby.q_index} of 3</span>}</div>
        </div>
      )}
      <div className="flex items-center gap-3">
        {lobby.phase === "question" && (
          <TimerRing msLeft={msLeft} total={lobby.question?.time_limit || 30} size={84} />
        )}
        {lobby.phase === "question" && (
          <div className="play-glass px-4 py-2 play-display text-xl">{answeredCount}<span className="text-white/40">/{connected || players.length}</span> <span className="play-label text-xs text-white/60">locked in</span></div>
        )}
        <div className="play-glass px-4 py-2"><span className="play-label text-xs text-white/60 mr-2">Code</span><span className="play-display text-2xl text-[color:var(--maize)] tracking-widest">{lobby.code}</span></div>
        <button className="play-glass p-3" onClick={() => { setMuted(!muted); setMute(!muted); }} aria-label="Sound">
          {muted ? <VolumeX className="h-5 w-5" /> : <Volume2 className="h-5 w-5" />}
        </button>
      </div>
    </div>
  );

  return (
    <div className="play-root h-svh" onPointerDown={unlockAudio}>
      <Backdrop />
      <TvStage>
      <div className="play-stripes top-0" />
      {lobby.phase !== "video" && topBar}
      <div className="relative z-10 flex h-[800px] w-full items-center justify-center px-12 pb-6">
        <AnimatePresence mode="wait">
          <motion.div key={lobby.phase === "question" || lobby.phase === "reveal" ? phaseKey : lobby.phase}
            initial={{ opacity: 0, y: 30, scale: 0.98 }} animate={{ opacity: 1, y: 0, scale: 1 }} exit={{ opacity: 0, y: -30, scale: 0.98 }}
            transition={{ duration: 0.35 }} className="w-full flex justify-center">
            {lobby.phase === "lobby" && <LobbyView lobby={lobby} players={players} host={host} clips={clips} onClips={setClips} />}
            {lobby.phase === "pick" && (
              <div className="relative">
                {/* the TV only mirrors: the host's phone (round 1) or last place's phone does the picking */}
                <GamePicker size="tv" lastGame={lobby.game_type} selected={lobby.pick_preview}
                  unavailable={lobby.calls_ready ? [] : ["hear_the_call"]} />
              </div>
            )}
            {lobby.phase === "video" && (
              <RoundIntro round={lobby.round} game={meta} video={VIDEOS[(lobby.video ?? 0) % VIDEOS.length]} paused={paused}
                onDone={() => run(`advance:${phaseKey}`, () => api.advance(session))} />
            )}
            {lobby.phase === "rules" && <RulesStage game={meta} round={lobby.round} hostName={host?.nickname} />}
            {lobby.phase === "question" && (
              <div className="w-full flex flex-col items-center">
                <QuestionStage lobby={lobby} elapsed={elapsed} players={players} answers={answers}
                  onReplay={() => api.replayCall(session).catch((e) => setErr(e.message))} />
              </div>
            )}
            {lobby.phase === "reveal" && (
              <div className="w-full grid grid-cols-[minmax(0,1fr)_460px] gap-12 items-center">
                <RevealStage lobby={lobby} players={players} onReplay={() => api.replayCall(session).catch((e) => setErr(e.message))} />
                <div className="flex flex-col gap-4">
                  <div className="play-label text-[color:var(--maize)] text-xl">Standings</div>
                  <Leaderboard ranked={ranked} highlight={lastPoints} />
                  <div className="play-label text-white/55 text-lg mt-2 text-center">Next question in {revealLeft}s</div>
                </div>
              </div>
            )}
            {lobby.phase === "finished" && (
              <Finale ranked={ranked} hostName={host?.nickname} onNew={() => { clearHost(); setSession(null); }} />
            )}
          </motion.div>
        </AnimatePresence>
      </div>
      {paused && lobby.phase !== "lobby" && (
        <div className="absolute inset-0 z-40 grid place-items-center bg-[#00172e]/80 backdrop-blur-sm">
          <div className="text-center">
            <div className="play-display play-slam text-[10rem] leading-none play-shimmer">Timeout</div>
            <div className="play-label text-white/70 text-2xl mt-4">{host ? `${host.nickname} paused the game` : "Game paused"}</div>
          </div>
        </div>
      )}
      </TvStage>
      {err && <div className="fixed bottom-4 left-1/2 -translate-x-1/2 z-50 rounded-xl bg-[#bb0000] px-5 py-3 font-semibold">{err}</div>}
    </div>
  );
}

function Setup({ onCreated }: { onCreated: (s: HostSession) => void }) {
  const [from, setFrom] = useState(2000), [to, setTo] = useState(2025), [busy, setBusy] = useState(false), [err, setErr] = useState("");
  return (
    <div className="play-root">
      <Backdrop /><div className="play-stripes top-0" />
      <div className="relative z-10 min-h-svh flex flex-col items-center justify-center gap-10 px-6">
        <motion.div initial={{ scale: 0.8, opacity: 0 }} animate={{ scale: 1, opacity: 1 }}><Brand /></motion.div>
        <div className="play-glass p-8 w-full max-w-xl flex flex-col gap-6">
          <div className="play-display text-3xl text-center">Show the game on this screen</div>
          <div className="text-white/60 text-center -mt-3">Players join on their phones. One of them taps “I'm the host” to run the game.</div>
          <SeasonRange from={from} to={to} onChange={(f, t) => { setFrom(f); setTo(t); }} />
          <button className="play-btn text-2xl" disabled={busy} onClick={async () => {
            unlockAudio(); setBusy(true);
            try { onCreated(await api.create(from, to)); } catch (e: any) { setErr(e.message); setBusy(false); }
          }}>Open the game</button>
          {err && <div className="text-[#ff6b6b] text-center">{err}</div>}
        </div>
      </div>
    </div>
  );
}

function SeasonRange({ from, to, onChange }: { from: number; to: number; onChange: (f: number, t: number) => void }) {
  const sel = "play-input !py-3 text-center play-display text-2xl";
  return (
    <div>
      <div className="play-label text-white/60 text-xs mb-2 text-center">Seasons in play</div>
      <div className="flex items-center gap-3">
        <select className={sel} value={from} onChange={(e) => onChange(+e.target.value, Math.max(+e.target.value, to))}>
          {YEARS.map((y) => <option key={y} value={y} className="text-black">{y}</option>)}
        </select>
        <span className="play-display text-2xl text-white/50">to</span>
        <select className={sel} value={to} onChange={(e) => onChange(Math.min(from, +e.target.value), +e.target.value)}>
          {YEARS.map((y) => <option key={y} value={y} className="text-black">{y}</option>)}
        </select>
      </div>
    </div>
  );
}

function LobbyView({ lobby, players, host, clips, onClips }: { lobby: any; players: any[]; host?: any; clips: number; onClips: (n: number) => void }) {
  const url = `${window.location.origin}/play?code=${lobby.code}`;
  return (
    <div className="w-full max-w-[1500px] grid grid-cols-[minmax(0,1fr)_minmax(0,1.1fr)] gap-12 items-center">
      <div className="flex flex-col items-center gap-6">
        <Brand />
        <div className="play-glass play-maize-edge p-6 flex items-center gap-8">
          <div className="bg-white p-3 rounded-2xl"><QRCode value={url} size={210} fgColor="#00274c" /></div>
          <div>
            <div className="play-label text-white/60 text-sm">Scan, or go to</div>
            <div className="play-display text-2xl">{window.location.host}/play</div>
            <div className="play-label text-white/60 text-sm mt-4">Game code</div>
            <div className="play-display text-8xl tracking-[0.15em] text-[color:var(--maize)] leading-none">{lobby.code}</div>
            {window.location.hostname === "localhost" && (
              // phones can't reach "localhost": open the TV page on the laptop's network address instead
              <div className="mt-3 max-w-[280px] text-sm text-[#ffb4b4]">Phones can't open localhost. Open this page at the laptop's network address (shown by the dev server).</div>
            )}
          </div>
        </div>
      </div>
      <div className="flex flex-col gap-6">
        <div className="flex items-baseline justify-between">
          <div className="play-display text-5xl">The roster</div>
          <div className="play-label text-white/60">{players.length} joined</div>
        </div>
        <div className="play-glass p-6 min-h-[300px]">
          {players.length === 0 ? (
            <div className="h-[260px] grid place-items-center text-white/45 play-label">Waiting for the team to take the field…</div>
          ) : (
            <div className="grid grid-cols-2 gap-3">
              <AnimatePresence>
                {players.map((p: any) => (
                  <motion.div key={p.id} initial={{ opacity: 0, scale: 0.5, rotate: -6 }} animate={{ opacity: 1, scale: 1, rotate: 0 }}
                    transition={{ type: "spring", stiffness: 380, damping: 18 }}
                    className="flex items-center gap-3 rounded-2xl bg-black/30 px-3 py-2.5">
                    <Avatar p={p} size={44} /><span className="play-display text-3xl truncate">{p.nickname}</span>
                  </motion.div>
                ))}
              </AnimatePresence>
            </div>
          )}
        </div>
        <div className="play-glass px-6 py-4 flex items-center justify-between gap-6">
          <div>
            <div className="play-label text-white/55 text-xs">Host</div>
            <div className="play-display text-3xl flex items-center gap-3">
              {host ? <><Avatar p={host} size={40} /> {host.nickname}</> : <span className="text-white/60">Tap “I'm the host” on a phone</span>}
            </div>
          </div>
          <div className="text-right">
            <div className="play-label text-white/55 text-xs">Seasons</div>
            <div className="play-display text-3xl">{lobby.season_from}–{lobby.season_to}</div>
          </div>
        </div>
        <CallsLoader clips={clips} onClips={onClips} />
        <div className="text-white/50 text-sm">10 rounds · 3 questions each · a new game every 2 rounds, picked by whoever is in last.</div>
      </div>
    </div>
  );
}

// Hear the Call audio isn't on the site: pick the "hail-trivia-calls" folder once and this browser keeps it.
function CallsLoader({ clips, onClips }: { clips: number; onClips: (n: number) => void }) {
  const ref = useRef<HTMLInputElement>(null);
  const [busy, setBusy] = useState(false);
  useEffect(() => { ref.current?.setAttribute("webkitdirectory", ""); }, []);
  return (
    <div className="play-glass px-6 py-3 flex items-center justify-between gap-6">
      <div>
        <div className="play-label text-white/55 text-xs">Hear the Call</div>
        <div className="text-lg">{busy ? "Loading clips…" : clips ? `${clips} calls loaded on this laptop` : "Clips not loaded: the game is off until they are"}</div>
      </div>
      <button className="play-glass px-4 py-2 text-sm font-semibold" disabled={busy} onClick={() => ref.current?.click()}>
        {clips ? "Reload folder" : "Load clips folder"}
      </button>
      <input ref={ref} type="file" multiple hidden onChange={async (e) => {
        if (!e.target.files?.length) return;
        setBusy(true);
        try { onClips(await storeFolder(e.target.files)); } finally { setBusy(false); e.target.value = ""; }
      }} />
    </div>
  );
}

function RoundIntro({ round, game, video, onDone, paused }: { round: number; game: { title: string; how: string }; video: string; onDone: () => void; paused: boolean }) {
  const ref = useRef<HTMLVideoElement>(null);
  useEffect(() => {
    const v = ref.current;
    if (!v) return;
    if (paused) { v.pause(); return; }
    v.muted = isMuted();
    v.play().catch(() => { v.muted = true; v.play().catch(() => undefined); });   // autoplay blocked: play silent
    // safety net if "ended" never fires; restarts on resume
    const fallback = setTimeout(onDone, Math.max(2000, ((v.duration || 9) - v.currentTime) * 1000 + 2000));
    return () => clearTimeout(fallback);
  }, [video, paused]);
  return (
    <div className="fixed inset-0 z-20 bg-black">
      <video ref={ref} src={video} className="absolute inset-0 h-full w-full object-cover" playsInline onEnded={onDone} />
      <div className="absolute inset-0" style={{ background: "linear-gradient(180deg, rgba(0,23,46,0.0) 45%, rgba(0,23,46,0.92) 100%)" }} />
      <div className="absolute left-12 bottom-12">
        <div className="play-display play-slam text-[9rem] leading-none text-[color:var(--maize)] drop-shadow-[0_8px_0_#00274c]">Round {round}</div>
        <motion.div initial={{ opacity: 0, x: -40 }} animate={{ opacity: 1, x: 0 }} transition={{ delay: 0.5 }}
          className="mt-3 inline-flex items-center gap-4 rounded-2xl px-6 py-3" style={{ background: "rgba(0,39,76,0.85)", boxShadow: "inset 0 0 0 2px #ffcb05" }}>
          <span className="play-display text-4xl">{game.title}</span><span className="text-white/70 text-xl">{game.how}</span>
        </motion.div>
      </div>
      <button onClick={onDone} className="absolute right-8 bottom-8 play-btn ghost flex items-center gap-2">Skip <SkipForward className="h-4 w-4" /></button>
      <div className="play-stripes bottom-0" />
    </div>
  );
}

function Finale({ ranked, hostName, onNew }: { ranked: any[]; hostName?: string; onNew: () => void }) {
  const [confetti, setConfetti] = useState<any>(null);
  useEffect(() => { fetch("/confetti.json").then((r) => r.json()).then(setConfetti).catch(() => undefined); }, []);
  const podium = [ranked[1], ranked[0], ranked[2]];
  const heights = [260, 340, 200];
  return (
    <div className="w-full max-w-6xl flex flex-col items-center gap-8">
      {confetti && <Lottie animationData={confetti} loop={false} className="pointer-events-none fixed inset-0 z-30" />}
      <div className="play-display play-slam text-8xl play-shimmer">Champions</div>
      <div className="flex items-end gap-6">
        {podium.map((p, i) => p ? (
          <motion.div key={p.id} initial={{ height: 0, opacity: 0 }} animate={{ height: heights[i], opacity: 1 }}
            transition={{ delay: 0.3 + [1, 0, 2][i] * 0.4, type: "spring", stiffness: 120, damping: 16 }}
            className="w-64 rounded-t-3xl flex flex-col items-center justify-start pt-5 gap-2 relative"
            style={{ background: i === 1 ? "linear-gradient(180deg,#ffd84d,#c99a00)" : "linear-gradient(180deg,#134f8f,#00274c)" }}>
            <div className="absolute -top-20"><Avatar p={p} size={84} /></div>
            <div className={`play-display text-6xl ${i === 1 ? "text-[#00274c]" : "text-[color:var(--maize)]"}`}>{[2, 1, 3][i]}</div>
            <div className={`play-display text-3xl truncate max-w-[90%] ${i === 1 ? "text-[#00274c]" : ""}`}>{p.nickname}</div>
            <div className={`play-display text-2xl ${i === 1 ? "text-[#00274c]/80" : "text-white/70"}`}>{p.score.toLocaleString()}</div>
          </motion.div>
        ) : <div key={i} className="w-64" />)}
      </div>
      {ranked.length > 3 && <div className="w-full max-w-xl"><Leaderboard ranked={ranked.slice(3)} compact start={4} /></div>}
      <div className="flex gap-4">
        <div className="play-label text-white/60 text-lg self-center">{hostName ? `${hostName} can start a rematch` : "The host can start a rematch"}</div>
        <button className="play-btn ghost text-2xl" onClick={onNew}>New lobby</button>
      </div>
    </div>
  );
}

export type { GameType };

// The TV renders on a fixed 1600x900 canvas scaled to the window, so a laptop screen and the TV it mirrors to
// show the same layout, and nothing is cut off on a short window.
const W = 1600, H = 900;
function TvStage({ children }: { children: React.ReactNode }) {
  const [scale, setScale] = useState(1);
  useEffect(() => {
    const fit = () => setScale(Math.min(window.innerWidth / W, window.innerHeight / H));
    fit(); window.addEventListener("resize", fit);
    return () => window.removeEventListener("resize", fit);
  }, []);
  return (
    <div className="absolute left-1/2 top-1/2 z-10" style={{ width: W, height: H, transform: `translate(-50%, -50%) scale(${scale})` }}>
      {children}
    </div>
  );
}
