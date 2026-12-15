// The game picker: the coach in the middle, the eight games around him, and he points at whichever one is
// selected. Tap a game to select it, then Start. The same component runs on the TV (big, and read-only while a
// phone is picking) and on the picker's phone (compact).
import { motion } from "motion/react";
import type { GameType } from "../api";
import { GAMES } from "../games";

// Clockwise from 12 o'clock, matching GAMES order. Each direction has a pose in public/play/coach/.
const DIRS = ["up", "up-right", "right", "down-right", "down", "down-left", "left", "up-left"] as const;
const POSES = DIRS.map((d) => `/play/coach/${d}.webp`);
const IDLE = "up";

type Props = {
  selected: GameType | null;
  onSelect?: (g: GameType) => void;      // omit = read-only (the TV watching a phone pick)
  onStart?: () => void;
  lastGame?: GameType | null;
  size: "tv" | "phone";
};

export default function GamePicker({ selected, onSelect, onStart, lastGame, size }: Props) {
  const tv = size === "tv";
  // the stage: W x H, coach centred on (cx, cy), tiles on an ellipse around his chest
  // the down tile sits under his feet, so the ellipse is taller below than above
  // phone: sized so picker + Start fit a 375x667 screen with no scrolling; tiles are title-only (the blurb of the
  // selected game shows in the Start bar instead)
  const W = tv ? 1400 : 340, H = tv ? 790 : 418;
  const cx = W / 2, cy = tv ? 330 : 200;
  const rx = tv ? 560 : 118, ryUp = tv ? 270 : 170, ryDown = tv ? 380 : 186;
  const coachH = tv ? 460 : 196;
  const tileW = tv ? 290 : 104, tileH = tv ? 112 : 50;
  const sel = selected ? GAMES.findIndex((g) => g.id === selected) : -1;
  const pose = sel >= 0 ? POSES[sel] : `/play/coach/${IDLE}.webp`;

  return (
    <div className="relative flex flex-col items-center">
      <div className="relative" style={{ width: W, height: H }}>
        {/* coach: all poses stacked and preloaded, the selected one shown, so switching never flickers */}
        <div className="absolute" style={{ left: cx - coachH * 0.474, top: cy - coachH * 0.3, width: coachH * 0.948, height: coachH }}>
          <div className="absolute inset-x-[15%] bottom-[-4%] h-[10%] rounded-[50%] bg-black/45 blur-md" />
          {POSES.concat(`/play/coach/${IDLE}.webp`).map((src, i) => (
            <img key={i} src={src} alt="" draggable={false}
              className="absolute inset-0 h-full w-full object-contain transition-opacity duration-150 select-none"
              style={{ opacity: src === pose && (i < 8 || sel < 0) ? 1 : 0 }} />
          ))}
        </div>
        {GAMES.map((g, i) => {
          const a = (i * Math.PI) / 4;
          const x = cx + rx * Math.sin(a);
          const y = cy - (Math.cos(a) >= 0 ? ryUp : ryDown) * Math.cos(a);
          const on = i === sel;
          return (
            <motion.button key={g.id} type="button" disabled={!onSelect}
              onClick={() => onSelect?.(g.id)}
              initial={{ opacity: 0, scale: 0.6 }} animate={{ opacity: 1, scale: on ? 1.08 : 1 }}
              transition={{ delay: i * 0.04, type: "spring", stiffness: 300, damping: 20 }}
              className={`absolute rounded-2xl text-left ${on ? "play-maize-edge" : ""} ${onSelect ? "cursor-pointer" : "cursor-default"}`}
              style={{
                left: x - tileW / 2, top: y - tileH / 2, width: tileW, height: tileH,
                padding: tv ? "14px 18px" : "6px 9px", display: tv ? undefined : "flex", alignItems: "center",
                background: on ? "linear-gradient(160deg,#ffd84d,#ffcb05)" : "linear-gradient(180deg, rgba(11,58,110,0.85), rgba(0,23,46,0.9))",
                border: on ? "none" : "1px solid rgba(255,203,5,0.25)",
                color: on ? "#00274c" : "#fff",
              }}>
              <div className={`play-display leading-[1.05] ${tv ? "text-[1.9rem]" : "text-[0.95rem]"} ${on ? "" : "text-[color:var(--maize)]"}`}>{g.title}</div>
              {tv && <div className={`text-base mt-1 ${on ? "text-[#00274c]/80" : "text-white/65"}`}>{g.blurb}</div>}
              {g.id === lastGame && (
                <span className={`absolute -top-2 right-2 rounded-full bg-black/70 px-2 play-label text-white/70 ${tv ? "text-[11px] py-0.5" : "text-[7px]"}`}>last game</span>
              )}
            </motion.button>
          );
        })}
      </div>
      {onStart && tv && (
        <button className="play-btn absolute right-0 bottom-0 text-3xl px-14 py-4" disabled={!selected} onClick={onStart}>
          {selected ? "Start" : "Pick a game"}
        </button>
      )}
      {onStart && !tv && (
        // pinned to the bottom of the phone so Start is always reachable without scrolling
        <div className="fixed inset-x-0 bottom-0 z-20 px-4 pb-4 pt-3 bg-gradient-to-t from-[#00172e] via-[#00172e]/95 to-transparent">
          <div className="max-w-lg mx-auto flex items-center gap-3">
            <div className="flex-1 min-w-0">
              <div className="play-display text-lg leading-none truncate">{sel >= 0 ? GAMES[sel].title : "Tap a game"}</div>
              <div className="text-white/60 text-xs truncate">{sel >= 0 ? GAMES[sel].blurb : "The coach points at your pick"}</div>
            </div>
            <button className="play-btn text-2xl px-8" disabled={!selected} onClick={onStart}>Start</button>
          </div>
        </div>
      )}
    </div>
  );
}
