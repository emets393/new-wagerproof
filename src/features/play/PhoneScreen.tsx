// The phone: join, then answer. It shows only what a player needs (inputs, private hints, own result); the
// question itself is on the TV. Everything it sends is checked and scored on the server.
import { useEffect, useMemo, useState } from "react";
import { motion, AnimatePresence } from "motion/react";
import { Lightbulb, Check, X, Lock, Search, Flag, Pause, Play, SkipForward, Crown, RotateCcw } from "lucide-react";
import { api, clearSeat, normalize, playerOptions, seatSession, type GameType, type Lobby, type PlayerOption, type SeatSession } from "./api";
import { useCountdown, useLobby, useServerClock } from "./useLobby";
import { matchScore } from "./match";
import { GAMES, gameMeta } from "./games";
import { Avatar, Backdrop, Brand, ConfirmButton, HomeButton } from "./components/ui";
import GamePicker from "./components/GamePicker";
import { Lineup } from "./components/tv";

export default function PhoneScreen({ initialCode = "" }: { initialCode?: string }) {
  const [seat, setSeat] = useState<SeatSession | null>(() => {
    const s = seatSession();
    // a code in the link for a different game means a new game: don't resume the old seat
    return s && (!initialCode || s.code === initialCode.toUpperCase()) ? s : null;
  });
  const { lobby, players, ranked, answers, missing } = useLobby(seat?.lobbyId);
  const offset = useServerClock();
  const kb = useKeyboardOpen();

  useEffect(() => { if (missing) { clearSeat(); setSeat(null); } }, [missing]);
  useEffect(() => {
    if (!seat) return;
    const beat = () => api.heartbeat(seat).catch(() => undefined);
    beat();
    const t = setInterval(beat, 5000);
    return () => clearInterval(t);
  }, [seat?.playerId]);
  useEffect(() => { playerOptions(); }, []);   // warm the name list before the first question

  if (!seat || !lobby) return <JoinForm initialCode={initialCode} onJoined={setSeat} />;
  const me = players.find((p) => p.id === seat.playerId);
  const rank = ranked.findIndex((p) => p.id === seat.playerId) + 1;
  const mine = answers.find((a) => a.player_id === seat.playerId);
  const isHost = lobby.host_player_id === seat.playerId;
  const host = players.find((p) => p.id === lobby.host_player_id);
  const paused = !!lobby.paused_at && lobby.phase !== "lobby";
  const typingNow = kb && lobby.phase === "question";   // keyboard up: give the box and suggestions the room

  return (
    <div className="play-root play-phone">
      <Backdrop />
      <div className="play-stripes top-0" />
      <div className={`relative z-10 flex min-h-svh flex-col px-4 ${typingNow ? "pt-1" : "pt-5"} pb-8 max-w-lg mx-auto`}>
        <div className={`flex items-center justify-between mb-3 ${typingNow ? "hidden" : ""}`}>
          <div className="flex items-center gap-2">
            {me && <Avatar p={me} size={36} />}
            <div>
              <div className="play-display text-xl leading-none flex items-center gap-1.5">{seat.nickname}
                {isHost && <span className="rounded bg-[color:var(--maize)] px-1.5 py-0.5 text-[9px] text-[#00274c] tracking-widest">HOST</span>}</div>
              <div className="play-label text-[10px] text-white/55">{rank ? `#${rank} · ` : ""}{(me?.score ?? 0).toLocaleString()} pts</div>
            </div>
          </div>
          <div className="flex items-center gap-2">
            <div className="text-right">
              <div className="play-label text-[10px] text-[color:var(--maize)]">{lobby.round ? `Round ${lobby.round} of 10` : "Lobby"}</div>
              <div className="play-display text-lg leading-none">{lobby.code}</div>
            </div>
            <HomeButton className="!px-2.5" />
          </div>
        </div>
        <AnimatePresence mode="wait">
          <motion.div key={`${lobby.phase}:${lobby.round}:${lobby.q_index}`} className="flex-1 flex flex-col"
            initial={{ opacity: 0, y: 16 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -16 }} transition={{ duration: 0.25 }}>
            {lobby.phase === "lobby" && (
              isHost ? <HostLobby seat={seat} lobby={lobby} count={players.length} /> : (
              <Center>
                <Brand size="sm" />
                <div className="play-display text-4xl mt-8">You're in!</div>
                <div className="text-white/65 mt-2">{host ? `Eyes on the TV. ${host.nickname} kicks off the game.` : "Eyes on the TV. Someone needs to run the game:"}</div>
                {!host && <ClaimHost seat={seat} />}
              </Center>)
            )}
            {lobby.phase === "pick" && (lobby.picker_id === seat.playerId || (!lobby.picker_id && isHost)
              ? <PickGame seat={seat} lobby={lobby} asHost={!lobby.picker_id} />
              : <Center><div className="play-label text-[color:var(--maize)]">New game</div>
                  <div className="play-display text-3xl mt-2">{players.find((p) => p.id === (lobby.picker_id ?? lobby.host_player_id))?.nickname ?? "The host"} is picking</div>
                  <div className="text-white/60 mt-2">{lobby.picker_id ? "Last place picks the next game." : "The host picks the first game."}</div></Center>)}
            {lobby.phase === "video" && (
              <Center>
                <div className="play-display play-slam text-7xl text-[color:var(--maize)]">Round {lobby.round}</div>
                <div className="play-display text-3xl mt-4">{gameMeta(lobby.game_type).title}</div>
                <div className="text-white/65 mt-2">{gameMeta(lobby.game_type).how}</div>
              </Center>
            )}
            {lobby.phase === "rules" && (
              <div className="flex-1 flex flex-col gap-4">
                <div className="text-center">
                  <div className="play-label text-[color:var(--maize)]">How to play</div>
                  <div className="play-display text-4xl">{gameMeta(lobby.game_type).title}</div>
                </div>
                <div className="play-glass p-4 flex flex-col gap-2 text-[15px] leading-snug">
                  {gameMeta(lobby.game_type).rules.map((t, i) => <div key={i}>{i + 1}. {t}</div>)}
                </div>
                <div className="play-glass play-maize-edge p-4 flex flex-col gap-2 text-[15px] leading-snug">
                  {gameMeta(lobby.game_type).scoring.map((t, i) => <div key={i}>★ {t}</div>)}
                </div>
                {isHost ? (
                  <button className="play-btn text-3xl py-5 mt-auto" onClick={() => api.host(seat, "advance")}>Ready</button>
                ) : (
                  <div className="text-center text-white/60 mt-auto">Waiting for {host?.nickname ?? "the host"} to tap Ready…</div>
                )}
              </div>
            )}
            {lobby.phase === "question" && <Answer key={`${lobby.round}:${lobby.q_index}`} seat={seat} lobby={lobby} offset={offset} mine={mine} />}
            {lobby.phase === "reveal" && <MyResult lobby={lobby} seat={seat} rank={rank} />}
            {lobby.phase === "finished" && (
              <Center>
                <div className="play-label text-[color:var(--maize)]">Final</div>
                <div className="play-display play-slam text-8xl mt-2">#{rank}</div>
                <div className="play-display text-3xl mt-2">{(me?.score ?? 0).toLocaleString()} points</div>
                <div className="text-white/65 mt-4">{rank === 1 ? "Champions of the West." : "Those who stay will be champions. Rematch?"}</div>
                {isHost && <button className="play-btn text-2xl mt-8 w-full" onClick={() => api.host(seat, "rematch")}>Rematch</button>}
                <button className="play-btn ghost text-xl mt-3 w-full" onClick={() => { clearSeat(); window.location.href = "/play"; }}>Leave game</button>
              </Center>
            )}
          </motion.div>
        </AnimatePresence>
        {isHost && !typingNow && !["lobby", "pick", "finished"].includes(lobby.phase) && <HostBar seat={seat} lobby={lobby} />}
      </div>
      {paused && (
        <div className="fixed inset-0 z-30 grid place-items-center bg-[#00172e]/85 backdrop-blur-sm px-6 text-center">
          <div>
            <div className="play-display play-slam text-7xl play-shimmer">Timeout</div>
            <div className="text-white/70 mt-3">{isHost ? "You paused the game." : `${host?.nickname ?? "The host"} paused the game.`}</div>
            {isHost && (
              <button className="play-btn text-2xl mt-8 w-full flex items-center justify-center gap-2" onClick={() => api.host(seat, "resume")}>
                <Play className="h-6 w-6" /> Resume
              </button>
            )}
          </div>
        </div>
      )}
    </div>
  );
}

const YEARS = Array.from({ length: 2025 - 1986 + 1 }, (_, i) => 1986 + i);

function ClaimHost({ seat }: { seat: SeatSession }) {
  const [err, setErr] = useState("");
  return (
    <div className="w-full mt-6">
      <button className="play-btn w-full text-2xl flex items-center justify-center gap-2"
        onClick={() => api.claimHost(seat).catch((e) => setErr(e.message))}>
        <Crown className="h-6 w-6" /> I'm the host
      </button>
      {err && <div className="text-[#ff8080] mt-2">{err}</div>}
    </div>
  );
}

/** The host's lobby: season range and kick off. */
function HostLobby({ seat, lobby, count }: { seat: SeatSession; lobby: Lobby; count: number }) {
  const [err, setErr] = useState("");
  const set = (from: number, to: number) => api.host(seat, "set_range", { from, to }).catch((e) => setErr(e.message));
  const sel = "play-input !py-3 text-center play-display text-2xl";
  return (
    <div className="flex-1 flex flex-col justify-center gap-5">
      <div className="text-center">
        <div className="play-label text-[color:var(--maize)]">You're the host</div>
        <div className="play-display text-3xl">{count} player{count === 1 ? "" : "s"} in</div>
      </div>
      <div className="play-glass p-5">
        <div className="play-label text-white/60 text-xs mb-2 text-center">Seasons in play</div>
        <div className="flex items-center gap-2">
          <select className={sel} value={lobby.season_from} onChange={(e) => set(+e.target.value, Math.max(+e.target.value, lobby.season_to))}>
            {YEARS.map((y) => <option key={y} value={y} className="text-black">{y}</option>)}
          </select>
          <span className="play-display text-xl text-white/50">to</span>
          <select className={sel} value={lobby.season_to} onChange={(e) => set(Math.min(lobby.season_from, +e.target.value), +e.target.value)}>
            {YEARS.map((y) => <option key={y} value={y} className="text-black">{y}</option>)}
          </select>
        </div>
      </div>
      <button className="play-btn text-3xl py-5" onClick={() => api.host(seat, "start").catch((e) => setErr(e.message))}>Kick off</button>
      <div className="text-white/50 text-sm text-center">10 rounds · 3 questions each · a new game every 2 rounds, picked by whoever is in last.</div>
      {err && <div className="text-[#ff8080] text-center">{err}</div>}
    </div>
  );
}

/** Always on the host's phone during a game: pause, and skip ahead past a video or reveal. */
function HostBar({ seat, lobby }: { seat: SeatSession; lobby: Lobby }) {
  const [err, setErr] = useState("");
  const act = (a: string) => api.host(seat, a).catch((e) => setErr(e.message));
  const canSkip = lobby.phase === "video" || lobby.phase === "reveal";
  const canReplay = lobby.question?.game_type === "hear_the_call" && (lobby.phase === "question" || lobby.phase === "reveal");
  return (
    <div className="sticky bottom-3 mt-4 z-20">
      <div className="play-glass p-2">
        <div className="play-label text-[10px] text-[color:var(--maize)] px-1 pb-1.5">Host controls</div>
        <div className="grid grid-cols-2 gap-2">
          <button className="play-btn ghost !px-2 !py-2.5 flex items-center justify-center gap-1.5 !text-sm min-w-0" onClick={() => act("pause")}>
            <Pause className="h-4 w-4 shrink-0" /> Pause
          </button>
          <ConfirmButton label="End game" confirm="Tap again" onConfirm={() => act("end")} className="play-btn ghost !px-2 !py-2.5 flex items-center justify-center gap-1.5 !text-sm min-w-0" />
          {canReplay && (
            <button className="play-btn ghost !px-2 !py-2.5 flex items-center justify-center gap-1.5 !text-sm min-w-0" onClick={() => act("replay_call")}>
              <RotateCcw className="h-4 w-4 shrink-0" /> Play again
            </button>
          )}
          {canSkip && (
            <button className="play-btn ghost !px-2 !py-2.5 flex items-center justify-center gap-1.5 !text-sm min-w-0" onClick={() => act("advance")}>
              <SkipForward className="h-4 w-4 shrink-0" /> {lobby.phase === "video" ? "Skip video" : "Next"}
            </button>
          )}
        </div>
      </div>
      {err && <div className="text-[#ff8080] text-center text-sm mt-1">{err}</div>}
    </div>
  );
}

const Center = ({ children }: { children: React.ReactNode }) => (
  <div className="flex-1 flex flex-col items-center justify-center text-center px-2">{children}</div>
);

function JoinForm({ initialCode, onJoined }: { initialCode: string; onJoined: (s: SeatSession) => void }) {
  const [code, setCode] = useState(initialCode.toUpperCase());
  const [name, setName] = useState(localStorage.getItem("mich-play-name") || "");
  const [err, setErr] = useState(""), [busy, setBusy] = useState(false);
  return (
    <div className="play-root play-phone">
      <Backdrop /><div className="play-stripes top-0" />
      <div className="relative z-10 min-h-svh flex flex-col items-center justify-center gap-8 px-5 max-w-md mx-auto">
        <Brand />
        <form className="play-glass p-6 w-full flex flex-col gap-4" onSubmit={async (e) => {
          e.preventDefault(); setBusy(true); setErr("");
          try {
            localStorage.setItem("mich-play-name", name.trim());
            onJoined(await api.join(code, name));
          } catch (e: any) { setErr(e.message); } finally { setBusy(false); }
        }}>
          <label className="play-label text-xs text-white/60">Game code</label>
          <input className="play-input play-display text-3xl tracking-[0.3em] text-center uppercase" maxLength={4} value={code}
            onChange={(e) => setCode(e.target.value.toUpperCase())} autoCapitalize="characters" autoComplete="off" />
          <label className="play-label text-xs text-white/60 mt-2">Your name</label>
          <input className="play-input text-xl" maxLength={16} value={name} onChange={(e) => setName(e.target.value)} autoComplete="nickname" />
          <button className="play-btn text-2xl mt-3" disabled={busy || code.length !== 4 || !name.trim()}>Take the field</button>
          {err && <div className="text-[#ff8080] text-center">{err}</div>}
        </form>
      </div>
    </div>
  );
}

function PickGame({ seat, lobby, asHost }: { seat: SeatSession; lobby: Lobby; asHost: boolean }) {
  const [err, setErr] = useState("");
  const [sel, setSel] = useState<GameType | null>(null);
  return (
    <div className="flex flex-col items-center">
      <div className="text-center mb-1">
        <div className="play-label text-[color:var(--maize)]">{asHost ? "You're the host" : "You're in last. Your call."}</div>
        <div className="play-display text-3xl">{asHost ? "Pick the first game" : "Pick the next game"}</div>
      </div>
      <GamePicker size="phone" selected={sel} lastGame={lobby.game_type}
        onSelect={(g) => { setSel(g); (asHost ? api.host(seat, "preview", { game: g }) : api.previewAsPlayer(seat, g)).catch(() => undefined); }}
        onStart={() => sel && (asHost ? api.host(seat, "pick", { game: sel }) : api.pickAsPlayer(seat, sel)).catch((e) => setErr(e.message))} />
      {err && <div className="text-[#ff8080] text-center mt-2">{err}</div>}
    </div>
  );
}

// ── Answering ───────────────────────────────────────────────────────────────────────────────────
/** True while the on-screen keyboard is up: the visual viewport shrinks well below the window. */
export function useKeyboardOpen() {
  const [open, setOpen] = useState(false);
  useEffect(() => {
    const vv = window.visualViewport;
    if (!vv) return;
    const on = () => setOpen(window.innerHeight - vv.height > 140);
    vv.addEventListener("resize", on);
    on();
    return () => vv.removeEventListener("resize", on);
  }, []);
  return open;
}

const TYPING: Record<string, boolean> = { guess_player: true, photo_puzzle: true, guess_stat_line: true, name_them_all: true, best_at_number: true, top5: true, guess_season: true };

// Phone layout rule: the keyboard covers the bottom half of the screen, so everything a player needs WHILE typing
// (timer, hints, the box, the suggestions, right/wrong feedback) sits at the top. Hint and give-up sit above the box
// on typing games; on tap games (trivia, year) they sit under the choices as usual.
function Answer({ seat, lobby, offset, mine }: { seat: SeatSession; lobby: Lobby; offset: number; mine: any }) {
  const q = lobby.question || {};
  const g = q.game_type as string;
  const msLeft = useCountdown(lobby.phase_ends_at, offset, lobby.paused_at);
  const over = msLeft <= 0;
  const list = g === "name_them_all" || g === "best_at_number" || g === "top5" || g === "guess_season";
  const typing = !!TYPING[g];
  const kb = useKeyboardOpen();
  const [hints, setHints] = useState<any[]>([]);
  const [removed, setRemoved] = useState<string[]>([]);
  const [err, setErr] = useState("");
  const [picks, setPicks] = useState<{ player_id: number; name: string; correct?: boolean; spots?: number[] }[]>([]);
  const [lockedLocal, setLockedLocal] = useState(false);
  const locked = lockedLocal || !!mine?.is_final;
  const frac = Math.max(0, Math.min(1, msLeft / ((q.time_limit || 30) * 1000)));
  const hintCost = g === "guess_season" ? 100 : 200;

  const submit = async (answer: Record<string, unknown>, final = true) => {
    setErr("");
    try {
      const r = await api.submit(seat, answer, final);
      if (final) setLockedLocal(true);
      return r;
    } catch (e: any) { setErr(e.message); return null; }
  };
  const [gaveUp, setGaveUp] = useState(false);
  const giveUp = async () => { if (await submit({ give_up: true })) setGaveUp(true); };
  const hint = async () => {
    setErr("");
    try {
      const h = await api.hint(seat);
      if (h.remove) setRemoved(h.remove);
      setHints((x) => [...x, h]);
    } catch (e: any) {
      setErr(/no more hints/i.test(e.message) ? (g === "guess_season" ? "You've named every drafted starter" : "No more hints") : e.message);
    }
  };

  const actions = !over && !locked && (
    <div className="grid grid-cols-2 gap-2">
      <button onClick={hint} onPointerDown={(e) => typing && e.preventDefault()}
        className="play-btn ghost !py-2.5 flex items-center justify-center gap-1.5 text-base">
        <Lightbulb className="h-5 w-5 text-[color:var(--maize)]" /> Hint <span className="text-white/50 text-xs">−{hintCost}</span>
      </button>
      {/* everyone giving up ends the question early, no waiting out the clock */}
      <button onClick={giveUp} className="play-btn ghost !py-2.5 flex items-center justify-center gap-1.5 text-base">
        <Flag className="h-5 w-5 text-[#ff8080]" /> {list ? "I'm done" : "Give up"}
      </button>
    </div>
  );

  return (
    <div className="flex-1 flex flex-col gap-3">
      {/* sticky so the clock stays in view while scrolling a long pick list */}
      <div className="sticky top-0 z-20 -mx-4 px-4 pt-1 pb-2 bg-[#00172e]/90 backdrop-blur-sm">
        <div className="flex items-center justify-between">
          <div className="min-w-0">
            <div className="play-label text-[10px] text-[color:var(--maize)] truncate">{gameMeta(g).title}</div>
            {!kb && <div className="play-display text-xl leading-none">Question {lobby.q_index} <span className="text-white/40">of 3</span></div>}
          </div>
          <div className={`play-display ${kb ? "text-3xl" : "text-5xl"} leading-none tabular-nums ${frac < 0.2 ? "text-[#ff6b6b]" : ""}`}>
            {Math.max(0, Math.ceil(msLeft / 1000))}
          </div>
        </div>
        <div className="h-2 mt-1.5 rounded-full bg-white/10 overflow-hidden">
          <div className="h-full rounded-full" style={{ width: `${frac * 100}%`, background: frac < 0.2 ? "#ff3b3b" : "var(--maize)", transition: "width 0.1s linear" }} />
        </div>
      </div>

      {hints.length > 0 && !(locked && !list) && (
        // newest first and compact: on a typing game these sit right above the box, in view with the keyboard up
        <div className="flex flex-col gap-1.5">
          {[...hints].reverse().map((h, i) => (
            <div key={hints.length - i} className={`play-flip rounded-xl px-3 ${i === 0 ? "py-2" : "py-1 opacity-70"}`}
              style={{ background: "rgba(255,203,5,0.12)", boxShadow: "inset 0 0 0 1px rgba(255,203,5,0.45)" }}>
              <span className="play-label text-[10px] text-[color:var(--maize)] mr-2">{h.label}</span>
              <span className={`font-semibold ${i === 0 ? "text-base" : "text-sm"}`}>{h.remove ? "Two wrong answers removed" : h.value}</span>
              {h.detail && i === 0 && <div className="text-white/70 text-sm">{h.detail}</div>}
            </div>
          ))}
        </div>
      )}

      {typing && actions}

      {locked && !list ? (
        <Center>
          <Lock className="h-14 w-14 text-[color:var(--maize)]" />
          <div className="play-display text-4xl mt-3">{gaveUp ? "You gave up" : "Locked in"}</div>
          <div className="text-white/60 mt-1">Watch the TV for the answer.</div>
        </Center>
      ) : over ? (
        <Center><div className="play-display text-4xl">Time!</div></Center>
      ) : g === "season_trivia" || g === "hear_the_call" ? (
        <div className="grid grid-cols-1 gap-3 flex-1">
          {(q.choices || []).map((c: string, i: number) => (
            <button key={c} disabled={removed.includes(c)} onClick={() => submit({ choice: c })}
              className={`play-choice-${i} rounded-2xl px-5 py-4 text-left play-display text-2xl leading-tight shadow-xl disabled:opacity-15`}>
              <span className="opacity-70 mr-3">{["◆", "●", "▲", "■"][i]}</span>{c}
            </button>
          ))}
        </div>
      ) : g === "the_game" ? (
        <YearPick from={lobby.season_from} to={lobby.season_to} onLock={(y) => submit({ season: y })} />
      ) : list ? (
        <ListEntry lobby={lobby} picks={picks} done={locked} kb={kb}
          field={g === "guess_season" && (
            // your own field: a check on every starter you've named; the newest hint makes its circle pulse
            <Lineup spots={q.spots || []} maxH={150} stacked glow={hints.length ? hints[hints.length - 1].spot : null}
              marks={Object.fromEntries([...(mine?.picks || []), ...picks].flatMap((pk: any) => (pk.spots || []).map((i: number) => [i, true])))} />
          )}
          onAdd={async (o) => {
            const r = await submit({ player_id: o.player_id }, false);
            if (r && !r.duplicate) setPicks((p) => [{ player_id: o.player_id, name: o.player, correct: r.correct, spots: r.spots }, ...p]);
            return r;
          }} />
      ) : (
        <PlayerPick lobby={lobby} kb={kb} onLock={(o) => submit({ player_id: o.player_id })} />
      )}

      {!typing && actions && <div className="mt-auto">{actions}</div>}
      {err && <div className="text-[#ff8080] text-center">{err}</div>}
    </div>
  );
}

function useMatches(query: string, lobby: Lobby, limit: number) {
  const [opts, setOpts] = useState<PlayerOption[]>([]);
  useEffect(() => { playerOptions().then(setOpts); }, []);
  return useMemo(() => {
    const words = normalize(query).split(" ").filter(Boolean);
    if (!words.length) return [];
    const inRange = (o: PlayerOption) => o.last_year >= lobby.season_from && o.first_year <= lobby.season_to;
    // best spelling match first, then players from the seasons in play, then the most recent
    return opts.map((o) => ({ o, sc: matchScore(words, o.search) })).filter((x) => x.sc > 0)
      .sort((a, b) => b.sc - a.sc || Number(inRange(b.o)) - Number(inRange(a.o)) || b.o.last_year - a.o.last_year)
      .slice(0, limit).map((x) => x.o);
  }, [query, opts, lobby.season_from, lobby.season_to, limit]);
}

/** The name box. Enter takes the top suggestion, so "harb" + Go works without reaching for the list. */
function SearchBox({ value, onChange, onEnter, placeholder, inputRef }:
  { value: string; onChange: (s: string) => void; onEnter: () => void; placeholder: string; inputRef?: React.Ref<HTMLInputElement> }) {
  return (
    <form className="relative" onSubmit={(e) => { e.preventDefault(); onEnter(); }}>
      <Search className="absolute left-4 top-1/2 -translate-y-1/2 h-5 w-5 text-white/40" />
      <input ref={inputRef} className="play-input !pl-12 !py-3" placeholder={placeholder} value={value} onChange={(e) => onChange(e.target.value)}
        autoComplete="off" autoCorrect="off" autoCapitalize="words" spellCheck={false} enterKeyHint="go" />
      {value && (
        <button type="button" aria-label="Clear" onPointerDown={(e) => e.preventDefault()} onClick={() => onChange("")}
          className="absolute right-2 top-1/2 -translate-y-1/2 h-9 w-9 grid place-items-center text-white/50"><X className="h-5 w-5" /></button>
      )}
    </form>
  );
}

function Suggestion({ o, onPick, top }: { o: PlayerOption; onPick: () => void; top: boolean }) {
  return (
    // pointerdown preventDefault keeps the box focused, so the keyboard stays up between names
    <button onPointerDown={(e) => e.preventDefault()} onClick={onPick}
      className={`play-glass !rounded-xl text-left px-4 py-2.5 flex justify-between items-center gap-3 ${top ? "play-maize-edge" : ""}`}>
      <span className="font-semibold text-[17px] leading-tight">{o.player}</span>
      <span className="play-label text-[10px] text-white/55 shrink-0">{o.position} · {o.first_year}–{o.last_year}</span>
    </button>
  );
}

function PlayerPick({ lobby, kb, onLock }: { lobby: Lobby; kb: boolean; onLock: (o: PlayerOption) => void }) {
  const [query, setQuery] = useState(""), [chosen, setChosen] = useState<PlayerOption | null>(null);
  const matches = useMatches(query, lobby, kb ? 4 : 6);
  const choose = (o?: PlayerOption) => { if (!o) return; (document.activeElement as HTMLElement | null)?.blur(); setChosen(o); };
  if (chosen) {
    return (
      <div className="flex flex-col gap-3">
        <div className="play-glass play-maize-edge p-5 text-center">
          <div className="play-label text-[10px] text-white/55 mb-1">Your answer</div>
          <div className="play-display text-4xl leading-none">{chosen.player}</div>
          <div className="play-label text-white/55 text-xs mt-2">{chosen.position} · {chosen.first_year}–{chosen.last_year}</div>
        </div>
        <button className="play-btn text-2xl" onClick={() => onLock(chosen)}>Lock it in</button>
        <button className="play-btn ghost" onClick={() => setChosen(null)}>Change</button>
      </div>
    );
  }
  return (
    <div className="flex flex-col gap-2">
      <SearchBox value={query} onChange={setQuery} onEnter={() => choose(matches[0])} placeholder="Type his name…" />
      {matches.map((o, i) => <Suggestion key={o.player_id} o={o} top={i === 0} onPick={() => choose(o)} />)}
      {query && !matches.length && <div className="text-white/50 text-sm px-1">No Michigan starter by that name</div>}
      {!query && <div className="text-white/45 text-sm px-1">Type a few letters, then tap him. Spelling doesn't have to be perfect.</div>}
    </div>
  );
}

function ListEntry({ lobby, picks, done, kb, field, onAdd }:
  { lobby: Lobby; picks: any[]; done: boolean; kb: boolean; field?: React.ReactNode; onAdd: (o: PlayerOption) => Promise<any> }) {
  const [query, setQuery] = useState("");
  const [flash, setFlash] = useState<{ name: string; ok: boolean; key: number } | null>(null);
  const matches = useMatches(query, lobby, kb ? 4 : 6).filter((m) => !picks.some((p) => p.player_id === m.player_id));
  const right = picks.filter((p) => p.correct).length;
  const add = async (o?: PlayerOption) => {
    if (!o) return;
    setQuery("");
    const r = await onAdd(o);
    if (r && !r.duplicate) setFlash({ name: o.player, ok: !!r.correct, key: Date.now() });
  };
  return (
    <div className="flex flex-col gap-2 flex-1">
      {!done && <SearchBox value={query} onChange={setQuery} onEnter={() => add(matches[0])} placeholder="Add a player…" />}
      {/* right/wrong shows right under the box, the only spot still visible with the keyboard up */}
      <AnimatePresence mode="popLayout">
        {flash && !query && (
          <motion.div key={flash.key} initial={{ opacity: 0, scale: 0.9 }} animate={{ opacity: 1, scale: 1 }} exit={{ opacity: 0 }}
            className="flex items-center gap-2 rounded-xl px-3 py-2.5 font-semibold"
            style={{ background: flash.ok ? "rgba(61,220,151,0.2)" : "rgba(255,80,80,0.16)" }}>
            {flash.ok ? <Check className="h-5 w-5 text-[#3ddc97]" /> : <X className="h-5 w-5 text-[#ff8080]" />}
            <span className="truncate">{flash.name}</span>
            <span className="ml-auto text-sm text-white/60 shrink-0">{flash.ok ? "+ found" : "not on it"}</span>
          </motion.div>
        )}
      </AnimatePresence>
      {!done && matches.map((o, i) => <Suggestion key={o.player_id} o={o} top={i === 0} onPick={() => add(o)} />)}
      {!done && query && !matches.length && <div className="text-white/50 text-sm px-1">No Michigan starter by that name</div>}
      {!kb && (
        <>
          <div className="flex items-center justify-between mt-1">
            <div className="play-display text-2xl"><span className="text-[color:var(--maize)]">{right}</span> found</div>
            {done && <span className="play-label text-xs text-[#3ddc97]">Done · waiting</span>}
          </div>
          {field}
          <div className="flex flex-wrap gap-1.5">
            {picks.map((p) => (
              <span key={p.player_id} className="flex items-center gap-1 rounded-lg px-2 py-1 text-sm font-semibold"
                style={{ background: p.correct ? "rgba(61,220,151,0.15)" : "rgba(255,80,80,0.12)" }}>
                {p.correct ? <Check className="h-4 w-4 text-[#3ddc97]" /> : <X className="h-4 w-4 text-[#ff8080]" />}{p.name}
              </span>
            ))}
          </div>
        </>
      )}
    </div>
  );
}

/** Every year in play on one screen (5 across), newest first; tap one, then lock. */
function YearPick({ from, to, onLock }: { from: number; to: number; onLock: (y: number) => void }) {
  const [year, setYear] = useState<number | null>(null);
  const years = Array.from({ length: to - from + 1 }, (_, i) => to - i);
  return (
    <div className="flex flex-col gap-3 flex-1">
      <div className="grid grid-cols-5 gap-1.5 overflow-y-auto max-h-[56svh]">
        {years.map((y) => (
          <button key={y} onClick={() => setYear(y)}
            className={`rounded-lg py-2 play-display text-lg ${year === y ? "bg-[color:var(--maize)] text-[#00274c]" : "bg-black/30 text-white"}`}>{y}</button>
        ))}
      </div>
      <button className="play-btn text-2xl" disabled={!year} onClick={() => year && onLock(year)}>
        {year ? `Lock in ${year}` : "Tap a year"}
      </button>
    </div>
  );
}

function MyResult({ lobby, seat, rank }: { lobby: Lobby; seat: SeatSession; rank: number }) {
  const r = (lobby.reveal?.results || []).find((x: any) => x.player_id === seat.playerId);
  const a = lobby.reveal?.answer || {};
  const good = (r?.points ?? 0) > 0;
  return (
    <Center>
      <motion.div initial={{ scale: 0.3, rotate: -10 }} animate={{ scale: 1, rotate: 0 }} transition={{ type: "spring", stiffness: 260, damping: 14 }}
        className="grid place-items-center rounded-full w-32 h-32" style={{ background: good ? "#3ddc97" : "#bb0000" }}>
        {good ? <Check className="h-20 w-20 text-[#00274c]" strokeWidth={3} /> : <X className="h-20 w-20 text-white" strokeWidth={3} />}
      </motion.div>
      <div className="play-display text-6xl mt-5">+{r?.points ?? 0}</div>
      {a.text && <div className="text-white/70 mt-2">Answer: <span className="font-semibold text-white">{a.text}</span></div>}
      <div className="play-label text-[color:var(--maize)] mt-4">You're #{rank}</div>
    </Center>
  );
}
