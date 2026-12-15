import { useEffect, useState } from "react";
import { motion, AnimatePresence } from "motion/react";
import { Home as HomeIcon } from "lucide-react";
import type { Player } from "../api";
import { PLAYER_COLORS } from "../games";

export function Backdrop() {
  return (
    <div className="play-backdrop">
      <div className="play-sweep" />
      <div className="play-sweep s2" />
    </div>
  );
}

/** Title lockup. Deliberately not the university's Block M: a wordmark in the team colors. */
export function Brand({ size = "lg" }: { size?: "sm" | "lg" }) {
  const big = size === "lg";
  return (
    <div className="flex flex-col items-center leading-none select-none">
      <div className={`play-label text-[color:var(--maize)] ${big ? "text-base md:text-xl" : "text-[10px]"}`}>Michigan Football</div>
      <div className={`play-display play-shimmer whitespace-nowrap text-center ${big ? "text-6xl md:text-8xl" : "text-2xl"}`}>Hail Trivia</div>
      {big && <div className="play-label text-white/60 text-xs md:text-sm mt-2">Those who stay will be champions</div>}
    </div>
  );
}

export function Avatar({ p, size = 44 }: { p: Pick<Player, "nickname" | "color">; size?: number }) {
  const c = PLAYER_COLORS[p.color % PLAYER_COLORS.length];
  return (
    <div className="grid place-items-center rounded-full play-display shrink-0"
      style={{ width: size, height: size, fontSize: size * 0.45, color: "#00274c",
               background: `radial-gradient(circle at 30% 30%, #fff8, transparent 55%), ${c}`,
               boxShadow: `0 0 0 3px #00274c, 0 0 0 5px ${c}66` }}>
      {p.nickname.slice(0, 1).toUpperCase()}
    </div>
  );
}

/** Circular countdown. Turns scarlet and pulses in the last five seconds. */
export function TimerRing({ msLeft, total, size = 132 }: { msLeft: number; total: number; size?: number }) {
  const r = size / 2 - 10, c = 2 * Math.PI * r;
  const frac = total > 0 ? Math.max(0, Math.min(1, msLeft / (total * 1000))) : 0;
  const secs = Math.ceil(msLeft / 1000);
  const urgent = secs <= 5;
  return (
    <div className={`relative rounded-full ${urgent && secs > 0 ? "play-danger" : ""}`} style={{ width: size, height: size }}>
      <svg width={size} height={size} className="-rotate-90">
        <circle cx={size / 2} cy={size / 2} r={r} stroke="rgba(255,255,255,0.12)" strokeWidth={10} fill="rgba(0,23,46,0.7)" />
        <circle cx={size / 2} cy={size / 2} r={r} stroke={urgent ? "#ff3b3b" : "var(--maize)"} strokeWidth={10} fill="none"
          strokeLinecap="round" strokeDasharray={c} strokeDashoffset={c * (1 - frac)}
          style={{ transition: "stroke-dashoffset 0.1s linear", filter: `drop-shadow(0 0 8px ${urgent ? "#ff3b3b" : "#ffcb05"})` }} />
      </svg>
      <div className={`absolute inset-0 grid place-items-center play-display ${urgent ? "text-[#ff6b6b]" : "text-white"}`}
        style={{ fontSize: size * 0.38 }}>{secs}</div>
    </div>
  );
}

export function Leaderboard({ ranked, highlight, max = 8, compact = false, start = 1 }:
  { ranked: Player[]; highlight?: Record<string, number>; max?: number; compact?: boolean; start?: number }) {
  return (
    <div className="flex flex-col gap-2">
      <AnimatePresence initial={false}>
        {ranked.slice(0, max).map((p, i) => (
          <motion.div key={p.id} layout transition={{ type: "spring", stiffness: 380, damping: 32 }}
            initial={{ opacity: 0, x: -30 }} animate={{ opacity: 1, x: 0 }} exit={{ opacity: 0 }}
            className={`flex items-center gap-3 rounded-2xl px-3 ${compact ? "py-1.5" : "py-2.5"} ${i + start === 1 ? "play-maize-edge" : ""}`}
            style={{ background: i + start === 1 ? "linear-gradient(90deg, rgba(255,203,5,0.22), rgba(0,39,76,0.6))" : "rgba(0,23,46,0.55)" }}>
            <div className={`play-display w-8 text-center ${i === 0 ? "text-[color:var(--maize)]" : "text-white/60"} ${compact ? "text-xl" : "text-2xl"}`}>{i + start}</div>
            <Avatar p={p} size={compact ? 32 : 40} />
            <div className={`flex-1 truncate font-semibold ${compact ? "text-lg" : "text-2xl"}`}>{p.nickname}</div>
            {highlight?.[p.id] ? (
              <motion.div initial={{ scale: 0.4, opacity: 0 }} animate={{ scale: 1, opacity: 1 }}
                className="play-display text-[#3ddc97] text-xl">+{highlight[p.id]}</motion.div>
            ) : null}
            <div className={`play-display tabular-nums ${compact ? "text-xl" : "text-3xl"}`}>{p.score.toLocaleString()}</div>
          </motion.div>
        ))}
      </AnimatePresence>
    </div>
  );
}

// Back to the /play start page. Leaving doesn't end anything: the saved game can be resumed from there.
export function HomeButton({ className = "" }: { className?: string }) {
  return (
    <a href="/play" className={`play-glass flex items-center gap-2 px-3 py-2 play-label text-xs text-white/80 ${className}`}>
      <HomeIcon className="h-4 w-4" /> Home
    </a>
  );
}

// Two taps for anything that ends a game: the first arms it for 3 seconds ("Tap again"), the second runs it.
export function ConfirmButton({ label, confirm = "Tap again", onConfirm, className = "" }:
  { label: React.ReactNode; confirm?: string; onConfirm: () => void; className?: string }) {
  const [armed, setArmed] = useState(false);
  useEffect(() => { if (!armed) return; const t = setTimeout(() => setArmed(false), 3000); return () => clearTimeout(t); }, [armed]);
  return (
    <button type="button" className={`${className} ${armed ? "!bg-[#bb0000] !text-white" : ""}`}
      onClick={() => (armed ? (setArmed(false), onConfirm()) : setArmed(true))}>
      {armed ? confirm : label}
    </button>
  );
}
