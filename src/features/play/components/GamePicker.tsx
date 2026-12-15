// The game picker: the coach in the middle, the nine games around him, and he points at whichever one is
// selected. Tap a game to select it, then Start. The same component runs on the TV (big, and read-only while a
// phone is picking) and on the picker's phone (compact).
import { motion } from "motion/react";
import type { GameType } from "../api";
import { GAMES } from "../games";

// The 8 poses in public/play/coach/, by the screen angle the arm points at (clockwise from straight up)
const POSES = [["up", 0], ["up-right", 45], ["right", 90], ["down-right", 135], ["down", 180],
  ["down-left", 225], ["left", 270], ["up-left", 315]] as const;
const IDLE = "up";

// Tile centres, clockwise from 12 o'clock in GAMES order: top row of 3, two down each side, two under his feet.
// Placed by hand (not on an ellipse) so each tile lands where one of his 8 poses actually points; with 9 games
// the two bottom tiles share "down".
const SLOTS = {
  tv:    { W: 1400, H: 790, cy: 330, coachH: 460, tileW: 290, tileH: 112,
           xy: [[700, 56], [1140, 56], [1240, 300], [1170, 560], [855, 734], [545, 734], [230, 560], [160, 300], [260, 56]] },
  phone: { W: 340, H: 418, cy: 200, coachH: 196, tileW: 104, tileH: 50,
           xy: [[170, 25], [288, 25], [288, 175], [288, 290], [230, 393], [110, 393], [52, 290], [52, 175], [52, 25]] },
};

type Props = {
  selected: GameType | null;
  onSelect?: (g: GameType) => void;      // omit = read-only (the TV watching a phone pick)
  onStart?: () => void;
  lastGame?: GameType | null;
  unavailable?: GameType[];              // shown greyed out (Hear the Call when the TV has no clips)
  size: "tv" | "phone";
};

export default function GamePicker({ selected, onSelect, onStart, lastGame, unavailable = [], size }: Props) {
  const tv = size === "tv";
  // phone: sized so picker + Start fit a 375x667 screen with no scrolling; tiles are title-only (the blurb of the
  // selected game shows in the Start bar instead)
  const { W, H, cy, coachH, tileW, tileH, xy } = SLOTS[size];
  const cx = W / 2;
  const sel = selected ? GAMES.findIndex((g) => g.id === selected) : -1;
  // he points from the shoulder, a little above the stage centre: nearest pose to the real angle to the tile
  let pose: string = IDLE;
  if (sel >= 0) {
    const [tx, ty] = xy[sel];
    const deg = (Math.atan2(tx - cx, (cy - coachH * 0.05) - ty) * 180 / Math.PI + 360) % 360;
    pose = POSES.reduce((b, p) => {
      const d = (x: number) => Math.min(Math.abs(deg - x), 360 - Math.abs(deg - x));
      return d(p[1]) < d(b[1]) ? p : b;
    })[0];
  }

  return (
    <div className="relative flex flex-col items-center">
      <div className="relative" style={{ width: W, height: H }}>
        {/* coach: all poses stacked and preloaded, the selected one shown, so switching never flickers */}
        <div className="absolute" style={{ left: cx - coachH * 0.474, top: cy - coachH * 0.3, width: coachH * 0.948, height: coachH }}>
          <div className="absolute inset-x-[15%] bottom-[-4%] h-[10%] rounded-[50%] bg-black/45 blur-md" />
          {POSES.map(([name]) => (
            <img key={name} src={`/play/coach/${name}.webp`} alt="" draggable={false}
              className="absolute inset-0 h-full w-full object-contain transition-opacity duration-150 select-none"
              style={{ opacity: name === pose ? 1 : 0 }} />
          ))}
        </div>
        {GAMES.map((g, i) => {
          const [x, y] = xy[i];
          const on = i === sel;
          const off = unavailable.includes(g.id);
          return (
            <motion.button key={g.id} type="button" disabled={!onSelect || off}
              onClick={() => onSelect?.(g.id)}
              initial={{ opacity: 0, scale: 0.6 }} animate={{ opacity: off ? 0.35 : 1, scale: on ? 1.08 : 1 }}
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
              {tv && <div className={`text-base mt-1 ${on ? "text-[#00274c]/80" : "text-white/65"}`}>{off ? "Load the clips on the TV to play" : g.blurb}</div>}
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
