import { useMemo } from "react";
import { motion } from "motion/react";
import { geoAlbersUsa, geoPath } from "d3-geo";
import { feature, mesh } from "topojson-client";
// pre-projected (AlbersUSA, 975x610): draw with a null projection, place points with the same projection
import statesTopo from "us-atlas/states-albers-10m.json";
import { nflTeam } from "../games";

const albers = geoAlbersUsa().scale(1300).translate([487.5, 305]);

export function UsMap({ lat, lon, label, sub }: { lat?: number | null; lon?: number | null; label?: string; sub?: string | null }) {
  const { states, borders } = useMemo(() => {
    const topo: any = statesTopo;
    const path = geoPath();
    return {
      states: (feature(topo, topo.objects.states) as any).features.map((f: any) => ({ id: f.id, d: path(f) })),
      borders: path(mesh(topo, topo.objects.states, (a: any, b: any) => a !== b)),
    };
  }, []);
  const pt = lat != null && lon != null ? albers([lon, lat]) : null;
  // keep the town name on the map near the coasts: hang it off the pin instead of centring it
  const anchor = !pt ? "middle" : pt[0] < 260 ? "start" : pt[0] > 715 ? "end" : "middle";
  // Michigan (FIPS 26) glows: every road leads to Ann Arbor
  return (
    <svg viewBox="0 0 975 610" className="w-full h-auto drop-shadow-[0_20px_40px_rgba(0,0,0,0.5)]">
      <defs>
        <radialGradient id="pin-glow"><stop offset="0%" stopColor="#ffcb05" stopOpacity="0.9" /><stop offset="100%" stopColor="#ffcb05" stopOpacity="0" /></radialGradient>
        <linearGradient id="land" x1="0" y1="0" x2="0" y2="1"><stop offset="0%" stopColor="#1a5aa3" /><stop offset="100%" stopColor="#0b3a6e" /></linearGradient>
      </defs>
      {states.map((s: any) => (
        <path key={s.id} d={s.d} fill={s.id === "26" ? "rgba(255,203,5,0.35)" : "url(#land)"} stroke="none" />
      ))}
      <path d={borders || ""} fill="none" stroke="rgba(255,255,255,0.28)" strokeWidth={0.8} />
      {pt && (
        <g transform={`translate(${pt[0]},${pt[1]})`}>
          <circle r={60} fill="url(#pin-glow)" />
          <circle r={14} fill="none" stroke="#ffcb05" strokeWidth={4} className="play-ping" />
          <motion.g initial={{ y: -80, opacity: 0 }} animate={{ y: 0, opacity: 1 }} transition={{ type: "spring", stiffness: 260, damping: 14 }}>
            <path d="M0 0 C -14 -22 -22 -32 -22 -44 A 22 22 0 1 1 22 -44 C 22 -32 14 -22 0 0 Z" fill="#ffcb05" stroke="#00274c" strokeWidth={4} />
            <circle cy={-44} r={8} fill="#00274c" />
          </motion.g>
          {label && (
            <g transform="translate(0, 30)">
              <text textAnchor={anchor} className="play-display" fontSize={34} fill="#fff" stroke="#00172e" strokeWidth={8} paintOrder="stroke">{label}</text>
              {sub && <text y={34} textAnchor={anchor} fontSize={22} fill="#ffcb05" stroke="#00172e" strokeWidth={6} paintOrder="stroke">{sub}</text>}
            </g>
          )}
        </g>
      )}
    </svg>
  );
}

/** The starting 11 on a field, each circle in the color of the NFL team that drafted him (N/A = undrafted). */
/** marks: spot index (sp.i) -> how many found him (or true for "you found him"); glow: a spot to pulse (hint). */
export function Formation({ spots, side, showNames = false, maxH = 640, marks, glow }:
  { spots: any[]; side: string; showNames?: boolean; maxH?: number; marks?: Record<number, number | boolean>; glow?: number | null }) {
  const offense = side === "offense";
  const vb = offense ? "-8.8 -1.6 17.6 7.0" : "-8.8 -8.2 17.6 9.8";
  return (
    <svg viewBox={vb} className="w-full" style={{ height: maxH }}>
      <defs>
        <linearGradient id="turf" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stopColor="#0d5c3a" /><stop offset="100%" stopColor="#08452b" />
        </linearGradient>
        <pattern id="mow" width="2" height="2" patternUnits="userSpaceOnUse">
          <rect width="2" height="1" fill="rgba(255,255,255,0.035)" />
        </pattern>
      </defs>
      <rect x={-8.8} y={-8.2} width={17.6} height={16} fill="url(#turf)" rx={0.3} />
      <rect x={-8.8} y={-8.2} width={17.6} height={16} fill="url(#mow)" />
      {[-6, -4, -2, 2, 4, 6].map((yy) => (
        <line key={yy} x1={-8.8} x2={8.8} y1={yy} y2={yy} stroke="rgba(255,255,255,0.18)" strokeWidth={0.04} />
      ))}
      {/* hash marks */}
      {Array.from({ length: 16 }, (_, i) => -7.5 + i).map((yy) => (
        <g key={yy}><line x1={-2.6} x2={-2.2} y1={yy / 2} y2={yy / 2} stroke="rgba(255,255,255,0.25)" strokeWidth={0.04} />
          <line x1={2.2} x2={2.6} y1={yy / 2} y2={yy / 2} stroke="rgba(255,255,255,0.25)" strokeWidth={0.04} /></g>
      ))}
      {/* line of scrimmage */}
      <line x1={-8.8} x2={8.8} y1={offense ? -0.62 : 0.62} y2={offense ? -0.62 : 0.62} stroke="#ffcb05" strokeWidth={0.07} strokeDasharray="0.3 0.2" opacity={0.9} />
      <text x={-8.5} y={offense ? -0.85 : 1.05} fontSize={0.32} fill="#ffcb05" className="play-label">Line of scrimmage</text>
      {spots.map((s, i) => {
        const t = nflTeam(s.nfl_team);
        const x = s.x, y = -s.y;
        return (
          <motion.g key={i} initial={{ opacity: 0, scale: 0.2 }} animate={{ opacity: 1, scale: 1 }}
            transition={{ delay: 0.08 * i, type: "spring", stiffness: 300, damping: 18 }}
            style={{ transformBox: "fill-box", transformOrigin: "center" } as any}>
            <circle cx={x} cy={y} r={0.5} fill="rgba(0,0,0,0.35)" transform="translate(0.05,0.08)" />
            {/* drafted: the team's logo on a white disc ringed in its color; undrafted: a dark N/A disc */}
            <circle cx={x} cy={y} r={0.46} fill={t ? "#f8fafc" : "#1f2a3a"} stroke={t ? t.primary : "#64748b"} strokeWidth={0.09} />
            {t?.logo ? (
              <image href={t.logo} x={x - 0.36} y={y - 0.36} width={0.72} height={0.72} preserveAspectRatio="xMidYMid meet" />
            ) : (
              <text x={x} y={y + 0.12} textAnchor="middle" fontSize={t ? 0.34 : 0.26} fontWeight={700}
                fill={t ? "#00274c" : "#fff"} className="play-display">{t ? t.abbr : "N/A"}</text>
            )}
            {t && s.draft_round && (
              <g><circle cx={x + 0.36} cy={y - 0.36} r={0.17} fill="#ffcb05" />
                <text x={x + 0.36} y={y - 0.3} textAnchor="middle" fontSize={0.17} fill="#00274c" fontWeight={800}>R{s.draft_round}</text></g>
            )}
            <text x={x} y={y + 0.78} textAnchor="middle" fontSize={0.24} fill="rgba(255,255,255,0.75)" className="play-label">{s.role}</text>
            {s.via && (
              // transfers: drafted from another school, said plainly so the logo isn't misleading
              <text x={x} y={y + (showNames && offense ? 1.34 : 1.02)} textAnchor="middle" fontSize={0.2} fill="#ffcb05" stroke="#00172e" strokeWidth={0.06}
                paintOrder="stroke" className="play-label">via {s.via}</text>
            )}
            {glow != null && s.i === glow && (
              <circle cx={x} cy={y} r={0.62} fill="none" stroke="#ffcb05" strokeWidth={0.1} className="play-ping" />
            )}
            {marks?.[s.i] ? (
              <motion.g initial={{ scale: 0 }} animate={{ scale: 1 }} transition={{ type: "spring", stiffness: 400, damping: 14 }}
                style={{ transformBox: "fill-box", transformOrigin: "center" } as any}>
                <circle cx={x - 0.36} cy={y - 0.36} r={0.2} fill="#3ddc97" stroke="#00172e" strokeWidth={0.05} />
                <path d={`M${x - 0.45} ${y - 0.36} l0.07 0.08 l0.13 -0.16`} fill="none" stroke="#00172e" strokeWidth={0.06} strokeLinecap="round" strokeLinejoin="round" />
                {typeof marks[s.i] === "number" && (marks[s.i] as number) > 1 && (
                  <text x={x - 0.36} y={y - 0.6} textAnchor="middle" fontSize={0.2} fill="#3ddc97" fontWeight={800}>×{marks[s.i] as number}</text>
                )}
              </motion.g>
            ) : null}
            {showNames && s.player && (
              <text x={x} y={y + (offense ? 1.08 : -0.66)} textAnchor="middle" fontSize={0.25} fill="#ffcb05"
                stroke="#00172e" strokeWidth={0.08} paintOrder="stroke">{s.player.split(" ").slice(-1)[0]}</text>
            )}
          </motion.g>
        );
      })}
    </svg>
  );
}

const BOX_ROWS: [string, string][] = [
  ["first_downs", "First downs"], ["rushing", "Rushing (att-yds)"], ["rush_td", "Rushing TDs"],
  ["passing", "Passing (c-a-yds)"], ["pass_td", "Passing TDs"], ["int_thrown", "INTs thrown"],
  ["total_yards", "Total yards"], ["turnovers", "Turnovers"], ["third_down", "3rd down"],
  ["penalties", "Penalties"], ["possession", "Possession"],
];
export function BoxScore({ mich, osu, location }: { mich: any; osu: any; location?: string }) {
  const rows = BOX_ROWS.filter(([k]) => mich?.[k] != null || osu?.[k] != null);
  return (
    <div className="play-glass overflow-hidden">
      <div className="grid grid-cols-[1fr_auto_1fr] items-stretch">
        <div className="px-6 py-2.5 text-center" style={{ background: "linear-gradient(180deg,#0b3a6e,#00274c)" }}>
          <div className="play-display text-4xl text-[color:var(--maize)]">Michigan</div>
        </div>
        <div className="grid place-items-center px-6 bg-black/30">
          <div className="play-label text-white/60 text-sm">{location ? `at ${location}` : "vs"}</div>
        </div>
        <div className="px-6 py-2.5 text-center" style={{ background: "linear-gradient(180deg,#9a0000,#5c0000)" }}>
          <div className="play-display text-4xl text-white">Ohio State</div>
        </div>
      </div>
      {rows.map(([k, label], i) => (
        <motion.div key={k} initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: 0.05 * i }}
          className={`grid grid-cols-[1fr_auto_1fr] items-center ${i % 2 ? "bg-white/[0.03]" : ""}`}>
          <div className="play-display text-[1.6rem] leading-tight text-center py-1 tabular-nums">{mich?.[k] ?? "—"}</div>
          <div className="play-label text-white/60 text-base text-center px-4 min-w-[240px]">{label}</div>
          <div className="play-display text-[1.6rem] leading-tight text-center py-1 tabular-nums">{osu?.[k] ?? "—"}</div>
        </motion.div>
      ))}
    </div>
  );
}

export function StatCard({ q, big = true }: { q: any; big?: boolean }) {
  const when = q.season_shown ?? (q.window_start ? `${q.window_start}–${q.window_end}` : "");
  return (
    <div className="play-glass play-maize-edge relative overflow-hidden px-8 py-7">
      <div className="absolute -right-10 -top-10 w-56 h-56 rounded-full" style={{ background: "radial-gradient(circle, rgba(255,203,5,0.25), transparent 70%)" }} />
      <div className="flex items-end justify-between gap-6 relative">
        <div>
          <div className="play-label text-[color:var(--maize)] text-sm">{q.position}{q.spot ? ` · ${q.spot}` : ""}</div>
          <div className={`play-display ${big ? "text-6xl" : "text-4xl"}`}>{when}</div>
          {q.window_start && <div className="play-label text-white/50 text-xs mt-1">one season in this window</div>}
        </div>
        {q.starts ? <div className="text-right"><div className="play-display text-5xl">{q.starts}</div><div className="play-label text-white/55 text-xs">starts</div></div> : null}
      </div>
      {q.stats?.length > 0 && (
        <div className={`grid ${q.stats.length > 4 ? "grid-cols-4" : "grid-cols-3"} gap-3 mt-6 relative`}>
          {q.stats.map((s: any, i: number) => (
            <motion.div key={s.label} initial={{ opacity: 0, y: 14, rotateX: 50 }} animate={{ opacity: 1, y: 0, rotateX: 0 }}
              transition={{ delay: 0.12 * i, type: "spring", stiffness: 240, damping: 20 }}
              className="rounded-2xl bg-black/30 border border-white/10 px-4 py-3">
              <div className={`play-display tabular-nums ${big ? "text-5xl" : "text-3xl"}`}>{Number(s.value).toLocaleString()}</div>
              <div className="play-label text-white/55 text-[11px] mt-1">{s.label}</div>
            </motion.div>
          ))}
        </div>
      )}
      {q.honors?.length > 0 && (
        <div className="flex flex-wrap gap-3 mt-6 relative">
          {q.honors.map((h: string, i: number) => (
            <motion.span key={h} initial={{ opacity: 0, scale: 0.6 }} animate={{ opacity: 1, scale: 1 }} transition={{ delay: 0.5 + 0.1 * i }}
              className="rounded-full px-5 py-2 text-2xl font-semibold" style={{ background: "linear-gradient(90deg,#ffcb05,#ffe680)", color: "#00274c" }}>
              ★ {h}
            </motion.span>
          ))}
        </div>
      )}
    </div>
  );
}

export function Jersey({ number, size = 260 }: { number: number | string; size?: number }) {
  return (
    <svg viewBox="0 0 200 200" width={size} height={size} className="drop-shadow-[0_25px_40px_rgba(0,0,0,0.55)]">
      <defs>
        <linearGradient id="jersey" x1="0" y1="0" x2="0" y2="1"><stop offset="0%" stopColor="#0f4a8a" /><stop offset="100%" stopColor="#00274c" /></linearGradient>
      </defs>
      <path d="M62 18 L84 10 Q100 24 116 10 L138 18 L182 46 L166 86 L146 76 L146 188 L54 188 L54 76 L34 86 L18 46 Z"
        fill="url(#jersey)" stroke="#ffcb05" strokeWidth={4} strokeLinejoin="round" />
      <path d="M18 46 L34 86 M182 46 L166 86" stroke="#ffcb05" strokeWidth={6} />
      <path d="M84 10 Q100 24 116 10" fill="none" stroke="#ffcb05" strokeWidth={6} />
      <text x="100" y="150" textAnchor="middle" fontSize="92" fill="#ffcb05" stroke="#fff" strokeWidth={3} paintOrder="stroke"
        style={{ fontFamily: "Anton, Impact, sans-serif" }}>{number}</text>
    </svg>
  );
}
