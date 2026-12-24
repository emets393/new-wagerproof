// TV (host) stages for each game: the question while the clock runs, then the reveal.
import { useEffect, useRef, useState } from "react";
import { motion } from "motion/react";
import { RotateCcw } from "lucide-react";
import type { AnswerRow, Lobby, Player } from "../api";
import { callUrl, type CallKind } from "../callAudio";
import { isMuted } from "../sound";
import { PLAYER_COLORS, nflTeam } from "../games";
import { BoxScore, Formation, Jersey, StatCard, UsMap } from "./visuals";
import { Avatar } from "./ui";
import { PHOTO_COLS, PHOTO_ROWS, PIECE_EVERY, PhotoPuzzle, piecesShown } from "./PhotoPuzzle";

const SHAPES = ["◆", "●", "▲", "■"];
export const CLUE_EVERY = 12;   // guess_player: matches play_hint in play_schema.sql
export const GAME_HINT_EVERY = 15; // the_game

function QuestionTitle({ text, sub }: { text: string; sub?: string }) {
  return (
    <motion.div initial={{ opacity: 0, y: -20 }} animate={{ opacity: 1, y: 0 }} className="text-center">
      <div className="play-display text-4xl md:text-6xl leading-tight drop-shadow-[0_6px_0_rgba(0,0,0,0.35)]">{text}</div>
      {sub && <div className="play-label text-[color:var(--maize)] text-sm mt-3">{sub}</div>}
    </motion.div>
  );
}

// Hear the Call: plays one clip (served from public/play/calls, see callAudio.ts), `plays` times with a short gap,
// over an equalizer that moves only while sound is actually coming out.
function CallPlayer({ id, kind, plays = 1, paused, replay = 0, onReplay, autoplay = true }:
  { id: string; kind: CallKind; plays?: number; paused: boolean; replay?: number; onReplay?: () => void; autoplay?: boolean }) {
  const ref = useRef<HTMLAudioElement>(null);
  const url = callUrl(kind, id);
  const [missing, setMissing] = useState(false);
  const [playing, setPlaying] = useState(false);
  const count = useRef(0);
  // host pressed "Play again" (TV button or host phone): start over from the top
  const firstReplay = useRef(replay);
  useEffect(() => { count.current = 0; setMissing(false); }, [id, kind]);
  useEffect(() => {
    const a = ref.current;
    if (!a || !url) return;
    if (paused) { a.pause(); return; }
    if (!autoplay && replay === firstReplay.current) return;   // reveal: silent unless the host asks
    a.muted = isMuted();
    a.play().catch(() => undefined);
  }, [url, paused]);
  useEffect(() => {
    const a = ref.current;
    if (!a || replay === firstReplay.current) return;
    a.currentTime = 0;
    a.muted = isMuted();
    a.play().catch(() => undefined);
  }, [replay]);
  return (
    <div className="flex flex-col items-center gap-3">
      {url && <audio ref={ref} src={url} preload="auto" onError={() => setMissing(true)} onPlay={() => setPlaying(true)} onPause={() => setPlaying(false)}
        onEnded={() => {
          setPlaying(false);
          count.current += 1;
          if (count.current < plays) setTimeout(() => ref.current?.play().catch(() => undefined), 1500);
        }} />}
      <div className="flex items-end gap-2 h-[120px]">
        {Array.from({ length: 24 }, (_, i) => (
          <motion.div key={i} className="w-3 rounded-full bg-[color:var(--maize)]"
            animate={{ height: playing ? [16, 40 + ((i * 37) % 80), 16 + ((i * 13) % 30), 90 - ((i * 23) % 60), 16] : 10 }}
            transition={playing ? { duration: 0.9 + (i % 5) * 0.12, repeat: Infinity, ease: "easeInOut" } : { duration: 0.3 }} />
        ))}
      </div>
      <div className="play-label text-white/60 text-sm">
        {missing ? "Couldn't load this clip" : playing ? (kind === "clean" ? "The full call" : "Listen…") : count.current >= plays ? "That's the call" : autoplay ? "Get ready…" : "Play again for the full call"}
      </div>
      {onReplay && url && (
        <button className="play-glass px-5 py-2 play-label text-sm flex items-center gap-2" onClick={onReplay}>
          <RotateCcw className="h-4 w-4" /> Play again
        </button>
      )}
    </div>
  );
}

function LiveFinds({ players, answers }: { players: Player[]; answers: AnswerRow[] }) {
  return (
    <div className="flex flex-wrap justify-center gap-3">
      {players.map((p) => {
        const a = answers.find((x) => x.player_id === p.id);
        return (
          <div key={p.id} className="flex items-center gap-3 rounded-full bg-black/35 pl-1.5 pr-5 py-1.5">
            <Avatar p={p} size={44} />
            <span className="font-semibold text-2xl">{p.nickname}</span>
            <motion.span key={a?.correct ?? 0} initial={{ scale: 1.8 }} animate={{ scale: 1 }}
              className="play-display text-4xl text-[color:var(--maize)]">{a?.correct ?? 0}</motion.span>
            {a?.is_final && <span className="text-[#3ddc97] text-lg">done</span>}
          </div>
        );
      })}
    </div>
  );
}

/** Offense and defense together. Side by side on the TV, stacked on a phone. */
export function Lineup({ spots, showNames = false, maxH, marks, glow, stacked = false }:
  { spots: any[]; showNames?: boolean; maxH: number; marks?: Record<number, number | boolean>; glow?: number | null; stacked?: boolean }) {
  return (
    <div className={`grid ${stacked ? "grid-cols-1 gap-2" : "grid-cols-2 gap-4"} w-full`}>
      {(["offense", "defense"] as const).map((side) => (
        <div key={side} className={`play-glass ${stacked ? "p-1.5 !rounded-xl" : "p-3"}`}>
          <div className={`play-label text-[color:var(--maize)] text-center ${stacked ? "text-[10px]" : "text-lg mb-1"}`}>{side}</div>
          <Formation spots={spots.filter((sp) => sp.side === side)} side={side} showNames={showNames} maxH={maxH} marks={marks} glow={glow} />
        </div>
      ))}
    </div>
  );
}

/** spot index -> how many players have named the starter there, from the live answer rows */
function foundCounts(answers: AnswerRow[]) {
  const m: Record<number, number> = {};
  for (const a of answers) for (const pk of (a.picks as any[]) || []) for (const i of pk.spots || []) m[i] = (m[i] || 0) + 1;
  return m;
}

export function QuestionStage({ lobby, elapsed, players, answers, onReplay }: { lobby: Lobby; elapsed: number; players: Player[]; answers: AnswerRow[]; onReplay?: () => void }) {
  const q = lobby.question || {};
  const g = q.game_type;
  const range = `${lobby.season_from}–${lobby.season_to}`;

  if (g === "season_trivia") {
    return (
      <div className="flex flex-col gap-10 w-full max-w-6xl">
        <QuestionTitle text={q.question} />
        <div className="grid grid-cols-2 gap-5">
          {(q.choices || []).map((c: string, i: number) => (
            <motion.div key={c} initial={{ opacity: 0, scale: 0.8, y: 20 }} animate={{ opacity: 1, scale: 1, y: 0 }}
              transition={{ delay: 0.15 + i * 0.08, type: "spring", stiffness: 260, damping: 20 }}
              className={`play-choice-${i} rounded-3xl px-8 py-7 flex items-center gap-5 shadow-2xl`}>
              <span className="text-4xl opacity-80">{SHAPES[i]}</span>
              <span className="play-display text-4xl md:text-5xl">{c}</span>
            </motion.div>
          ))}
        </div>
      </div>
    );
  }

  if (g === "hear_the_call") {
    return (
      <div className="flex flex-col gap-8 w-full max-w-6xl items-center">
        <QuestionTitle text={q.question} />
        <CallPlayer id={q.call_id} kind="bleeped" paused={!!lobby.paused_at} replay={lobby.call_replays} onReplay={onReplay} />
        <div className="grid grid-cols-2 gap-5 w-full">
          {(q.choices || []).map((c: string, i: number) => (
            <motion.div key={c} initial={{ opacity: 0, scale: 0.8, y: 20 }} animate={{ opacity: 1, scale: 1, y: 0 }}
              transition={{ delay: 0.15 + i * 0.08, type: "spring", stiffness: 260, damping: 20 }}
              className={`play-choice-${i} rounded-3xl px-7 py-6 flex items-center gap-5 shadow-2xl`}>
              <span className="text-4xl opacity-80">{SHAPES[i]}</span>
              <span className="play-display text-3xl md:text-4xl leading-tight">{c}</span>
            </motion.div>
          ))}
        </div>
      </div>
    );
  }

  if (g === "photo_puzzle") {
    const shown = piecesShown(elapsed), total = PHOTO_COLS * PHOTO_ROWS;
    return (
      <div className="flex flex-col items-center gap-5 w-full">
        <QuestionTitle text="Who is he?" sub={shown < total ? `${shown} of ${total} pieces · next in ${Math.ceil(shown * PIECE_EVERY - elapsed)}s` : "All pieces in"} />
        <PhotoPuzzle key={q.photo_id} id={q.photo_id} shown={shown} maxH={620} />
      </div>
    );
  }

  if (g === "guess_player") {
    const clues = q.clues || [];
    const shown = Math.min(clues.length, 1 + Math.floor(elapsed / CLUE_EVERY));
    const home = clues.find((c: any) => c.label === "Hometown");
    const homeShown = home && clues.indexOf(home) < shown;
    const next = shown < clues.length ? Math.ceil(shown * CLUE_EVERY - elapsed) : null;
    return (
      <div className="grid grid-cols-[minmax(0,1fr)_minmax(0,1.25fr)] gap-10 w-full max-w-[1500px] items-center">
        <div className="flex flex-col gap-3">
          <div className="play-display text-5xl mb-2">Who is he?</div>
          {clues.map((c: any, i: number) => i < shown ? (
            <div key={i} className="play-flip play-glass px-6 py-4 flex items-baseline gap-4">
              <span className="play-display text-[color:var(--maize)] text-2xl w-8">{i + 1}</span>
              <div>
                <div className="play-label text-white/55 text-xs">{c.label}</div>
                <div className="play-display text-3xl flex items-center gap-3">
                  {c.label === "NFL draft" && nflTeam(c.value)?.logo && (
                    <img src={nflTeam(c.value)!.logo!} alt="" className="h-10 w-10 rounded-full bg-white p-1 object-contain" />
                  )}
                  {c.value}
                </div>
                {c.detail && <div className="text-white/70 text-lg">{c.label === "Hometown" ? `${c.detail} High School` : c.detail}</div>}
              </div>
            </div>
          ) : (
            <div key={i} className="rounded-[22px] border-2 border-dashed border-white/15 px-6 py-4 flex items-center gap-4 text-white/35">
              <span className="play-display text-2xl w-8">{i + 1}</span>
              <span className="play-label text-sm">{i === shown && next != null ? `Next clue in ${next}s` : "Locked"}</span>
            </div>
          ))}
        </div>
        <div className="relative">
          <UsMap lat={homeShown ? home.lat : null} lon={homeShown ? home.lon : null}
            label={homeShown ? home.value : undefined} sub={homeShown ? home.detail : undefined} />
          {!homeShown && <div className="absolute inset-0 grid place-items-center play-display text-[9rem] text-white/10">?</div>}
        </div>
      </div>
    );
  }

  if (g === "guess_stat_line") {
    return (
      <div className="flex flex-col gap-8 w-full max-w-5xl">
        <QuestionTitle text={q.question} />
        <StatCard q={q} />
      </div>
    );
  }

  if (g === "guess_season") {
    return (
      <div className="flex flex-col gap-6 w-full max-w-[1400px]">
        <QuestionTitle text={q.question} sub="Circles = the NFL team that drafted him · R = round · N/A = undrafted · ✓ = someone named him" />
        <Lineup spots={q.spots || []} maxH={430} marks={foundCounts(answers)} />
        <LiveFinds players={players} answers={answers} />
      </div>
    );
  }

  if (g === "the_game") {
    const hints = (q.hints || []).slice(0, 2);
    const shown = Math.min(hints.length, Math.floor(elapsed / GAME_HINT_EVERY));
    return (
      <div className="flex flex-col gap-4 w-full max-w-5xl">
        <QuestionTitle text="The Game: what year?" />
        <BoxScore mich={q.michigan} osu={q.ohio_state} location={q.location} />
        <div className="flex justify-center gap-4">
          {hints.map((h: any, i: number) => i < shown ? (
            <div key={i} className="play-flip play-glass px-5 py-3"><span className="play-label text-white/55 text-xs mr-3">{h.label}</span><span className="play-display text-2xl">{h.value}</span></div>
          ) : (
            <div key={i} className="rounded-[22px] border-2 border-dashed border-white/15 px-5 py-3 play-label text-white/35 text-sm">Hint at {GAME_HINT_EVERY * (i + 1)}s</div>
          ))}
        </div>
      </div>
    );
  }

  if (g === "name_them_all") {
    return (
      <div className="flex flex-col items-center gap-6">
        <Jersey number={q.jersey} size={300} />
        <QuestionTitle text={`Name everyone who wore #${q.jersey}`} sub={`${q.total} starters · ${range}`} />
        <LiveFinds players={players} answers={answers} />
      </div>
    );
  }

  // best_at_number + top5: a five-slot board
  const slots = q.slots || [];
  return (
    <div className="grid grid-cols-[auto_minmax(0,1fr)] gap-12 items-center w-full max-w-[1400px]">
      {g === "best_at_number" ? <Jersey number={q.jersey} size={280} /> : (
        <div className="play-display text-[10rem] leading-none play-shimmer">TOP 5</div>
      )}
      <div className="flex flex-col gap-4">
        <div className="play-display text-4xl md:text-5xl">{q.question}</div>
        {slots.map((s: any, i: number) => (
          <motion.div key={i} initial={{ opacity: 0, x: 40 }} animate={{ opacity: 1, x: 0 }} transition={{ delay: 0.1 * i }}
            className="play-glass flex items-center gap-5 px-6 py-4">
            <div className="play-display text-4xl text-[color:var(--maize)] w-12">{s.rank}</div>
            <div className="play-display text-3xl flex-1 tracking-[0.3em] text-white/35">? ? ?</div>
            {g === "top5" && (
              <div className="text-right">
                <div className="play-display text-3xl tabular-nums">{Number(s.value).toLocaleString()}</div>
                <div className="play-label text-white/55 text-xs">
                  {s.opponent ? `vs ${s.opponent} · ${s.season}` : s.season ? s.season : `${s.first_season}–${s.last_season}`}
                </div>
              </div>
            )}
          </motion.div>
        ))}
        <div className="mt-2"><LiveFinds players={players} answers={answers} /></div>
      </div>
    </div>
  );
}

export function RevealStage({ lobby, players, onReplay }: { lobby: Lobby; players: Player[]; onReplay?: () => void }) {
  const r = lobby.reveal || {}, q = lobby.question || {}, g = r.game_type, a = r.answer || {};
  const results: any[] = r.results || [];
  const strip = (
    <div className="flex flex-wrap justify-center gap-4 mt-12">
      {results.map((x, i) => (
        <motion.div key={x.player_id} initial={{ opacity: 0, y: 20 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: 0.6 + i * 0.07 }}
          className="flex items-center gap-4 rounded-2xl bg-black/40 pl-3 pr-6 py-3"
          style={{ boxShadow: x.points > 0 ? "inset 0 0 0 2px #3ddc97" : "inset 0 0 0 2px rgba(255,255,255,0.08)" }}>
          <Avatar p={x} size={52} />
          <div>
            <div className="font-semibold text-2xl leading-tight">{x.nickname}</div>
            <div className="text-white/60 text-lg leading-tight">{x.answered ? x.answer : x.gave_up ? "gave up" : "no answer"}{x.hints ? ` · ${x.hints} hint${x.hints > 1 ? "s" : ""}` : ""}</div>
          </div>
          <div className={`play-display text-5xl ml-3 ${x.points > 0 ? "text-[#3ddc97]" : "text-white/35"}`}>+{x.points}</div>
        </motion.div>
      ))}
    </div>
  );

  let main: JSX.Element;
  if (g === "season_trivia" || g === "hear_the_call") {
    const counts = (q.choices || []).map((c: string) => results.filter((x) => x.answer === c).length);
    const call = g === "hear_the_call";
    main = (
      <div className="w-full max-w-6xl flex flex-col gap-8">
        {call ? <CallPlayer id={a.call_id} kind="clean" autoplay={false} paused={!!lobby.paused_at} replay={lobby.call_replays} onReplay={onReplay} />
              : <div className="play-display text-4xl text-center">{q.question}</div>}
        <div className="grid grid-cols-2 gap-5">
          {(q.choices || []).map((c: string, i: number) => {
            const right = c === a.text;
            return (
              <motion.div key={c} animate={{ opacity: right ? 1 : 0.28, scale: right ? 1.04 : 0.97 }}
                className={`play-choice-${i} rounded-3xl px-8 py-7 flex items-center gap-5 ${right ? "play-maize-edge" : ""}`}>
                <span className="text-4xl opacity-80">{SHAPES[i]}</span>
                <span className={`play-display flex-1 ${call ? "text-3xl leading-tight" : "text-5xl"}`}>{c}</span>
                <span className="play-display text-3xl opacity-80">{counts[i]}</span>
                {right && <span className="text-5xl">✓</span>}
              </motion.div>
            );
          })}
        </div>
        {a.detail && <div className="text-center play-label text-[color:var(--maize)]">{a.detail}</div>}
      </div>
    );
  } else if (g === "photo_puzzle") {
    main = (
      <div className="flex items-center gap-12">
        <PhotoPuzzle key={a.photo_id} id={a.photo_id} shown={PHOTO_COLS * PHOTO_ROWS} maxH={520} />
        <div className="flex flex-col gap-3 max-w-[560px]">
          <div className="play-label text-[color:var(--maize)]">The answer</div>
          <div className="play-display play-slam leading-[0.95] play-shimmer text-[5.5rem]">{a.text}</div>
          {a.detail && <div className="play-display text-4xl text-white/80">{a.detail}</div>}
        </div>
      </div>
    );
  } else if (g === "guess_season") {
    main = (
      <div className="w-full max-w-[1400px] flex flex-col items-center gap-4">
        <div className="play-display play-slam text-[4.5rem] leading-none play-shimmer">{a.text}</div>
        <Lineup spots={a.spots || []} showNames maxH={420}
          marks={Object.fromEntries((a.spots || []).filter((sp: any) => sp.found_by?.length).map((sp: any) => [sp.i, sp.found_by.length]))} />
      </div>
    );
  } else if (g === "the_game") {
    main = (
      <div className="flex flex-col items-center gap-4">
        <div className="play-label text-[color:var(--maize)]">The Game</div>
        <div className="play-display play-slam text-[11rem] leading-none play-shimmer">{a.text}</div>
        <div className="play-display text-5xl">{a.detail}</div>
      </div>
    );
  } else if (a.list) {
    main = (
      <div className="w-full max-w-6xl">
        <div className="play-display text-4xl text-center mb-6">{q.question}</div>
        <div className={`grid ${a.list.length > 8 ? "grid-cols-3" : a.list.length > 5 ? "grid-cols-2" : "grid-cols-1 max-w-3xl mx-auto"} gap-3`}>
          {a.list.map((x: any, i: number) => (
            <motion.div key={`${x.player_id}-${x.rank}-${i}`} initial={{ opacity: 0, rotateX: 80 }} animate={{ opacity: 1, rotateX: 0 }}
              transition={{ delay: 0.06 * i }} className="play-glass px-4 py-3 flex items-center gap-3"
              style={{ boxShadow: x.found_by?.length ? "inset 0 0 0 2px #3ddc97" : undefined }}>
              {g !== "name_them_all" && <span className="play-display text-3xl text-[color:var(--maize)] w-8">{x.rank}</span>}
              <div className="flex-1 min-w-0">
                <div className={`play-display truncate ${a.list.length > 8 ? "text-2xl" : "text-4xl"}`}>{x.player}</div>
                <div className="play-label text-white/55 text-sm">{x.position} · {x.years}</div>
              </div>
              <div className="flex -space-x-2">
                {(x.found_by || []).map((n: string) => {
                  const p = players.find((pp) => pp.nickname === n);
                  return p ? <Avatar key={n} p={p} size={30} /> : null;
                })}
              </div>
            </motion.div>
          ))}
        </div>
      </div>
    );
  } else {
    main = (
      <div className="flex flex-col items-center gap-3">
        <div className="play-label text-[color:var(--maize)]">The answer</div>
        {/* long names drop a size so the slammed, tilted text never runs off the edge */}
        <div className={`play-display play-slam leading-[0.95] text-center play-shimmer px-6 py-2 max-w-[1300px] ${String(a.text || "").length > 13 ? "text-[7rem]" : "text-[9rem]"}`}>{a.text}</div>
        {a.detail && <div className="play-display text-4xl text-white/80">{a.detail}</div>}
      </div>
    );
  }
  return <div className="flex flex-col items-center w-full">{main}{strip}</div>;
}

export function colorOf(p: { color: number }) { return PLAYER_COLORS[p.color % PLAYER_COLORS.length]; }

/** How-to-play, shown after the round video on the first round of each game type. The host taps Ready. */
export function RulesStage({ game, round, hostName }: { game: { title: string; rules: string[]; scoring: string[] }; round: number; hostName?: string }) {
  return (
    <div className="w-full max-w-[1300px] flex flex-col gap-8">
      <motion.div initial={{ opacity: 0, y: -20 }} animate={{ opacity: 1, y: 0 }} className="text-center">
        <div className="play-label text-[color:var(--maize)] text-xl">Rounds {round}–{round + 1} · how to play</div>
        <div className="play-display play-shimmer text-[6.5rem] leading-none mt-2">{game.title}</div>
      </motion.div>
      <div className="grid grid-cols-[1.25fr_1fr] gap-8">
        {[["How to play", game.rules], ["Scoring", game.scoring]].map(([label, items], col) => (
          <motion.div key={label as string} initial={{ opacity: 0, y: 20 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: 0.15 + col * 0.15 }}
            className={`play-glass p-8 ${col === 1 ? "play-maize-edge" : ""}`}>
            <div className="play-label text-[color:var(--maize)] text-lg mb-4">{label as string}</div>
            <ul className="flex flex-col gap-4">
              {(items as string[]).map((t, i) => (
                <motion.li key={i} initial={{ opacity: 0, x: -14 }} animate={{ opacity: 1, x: 0 }} transition={{ delay: 0.35 + col * 0.15 + i * 0.1 }}
                  className="flex gap-4 text-[1.6rem] leading-snug">
                  <span className="play-display text-[color:var(--maize)] shrink-0">{col === 0 ? i + 1 : "★"}</span><span>{t}</span>
                </motion.li>
              ))}
            </ul>
          </motion.div>
        ))}
      </div>
      <div className="text-center play-label text-white/60 text-xl play-pulse">
        Waiting for {hostName ?? "the host"} to tap Ready
      </div>
    </div>
  );
}
