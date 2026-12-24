// Photo Puzzle: an in-game photo of one Michigan player, put back together a piece at a time on the TV.
// The clock is the TV's own (elapsed since the question opened), so a refreshed TV rebuilds the same board:
// the piece order is seeded from the photo id, not Math.random.
import { useState } from "react";
import { motion } from "motion/react";

export const PHOTO_COLS = 5;
export const PHOTO_ROWS = 4;
export const PIECE_EVERY = 2;   // seconds; 20 pieces are all in by 38 s of the 45 s clock (play_time_limit)
export const photoUrl = (id: string) => `/play/photos/${id}.jpg`;

function seeded(seed: string) {
  let h = 2166136261;
  for (const ch of seed) h = Math.imul(h ^ ch.charCodeAt(0), 16777619);
  return () => { h = Math.imul(h ^ (h >>> 15), 2246822507); h = Math.imul(h ^ (h >>> 13), 3266489909); return ((h ^= h >>> 16) >>> 0) / 2 ** 32; };
}

/** Piece indexes in the order they go in. Random, but the middle (where his face and number usually are) goes in late. */
function pieceOrder(id: string) {
  const rnd = seeded(id);
  const cx = (PHOTO_COLS - 1) / 2, cy = (PHOTO_ROWS - 1) / 2;
  return Array.from({ length: PHOTO_COLS * PHOTO_ROWS }, (_, i) => {
    const c = i % PHOTO_COLS, r = Math.floor(i / PHOTO_COLS);
    const centre = 1 - Math.hypot((c - cx) / cx, (r - cy) / cy) / Math.SQRT2;   // 1 middle .. 0 corner
    return { i, k: rnd() + 0.7 * centre };
  }).sort((a, b) => a.k - b.k).map((x) => x.i);
}

export function piecesShown(elapsed: number) {
  return Math.min(PHOTO_COLS * PHOTO_ROWS, 1 + Math.floor(Math.max(0, elapsed) / PIECE_EVERY));
}

/** `shown` = how many pieces are in; pass the full count for the reveal. */
export function PhotoPuzzle({ id, shown, maxH = 640 }: { id: string; shown: number; maxH?: number }) {
  const [aspect, setAspect] = useState(1.5);
  const order = pieceOrder(id);
  const placed = new Set(order.slice(0, shown));
  const url = photoUrl(id);
  return (
    <div className="relative mx-auto rounded-3xl overflow-hidden bg-[#00152e] shadow-2xl ring-4 ring-[color:var(--maize)]/70"
      style={{ height: maxH, width: maxH * aspect, maxWidth: "100%" }}>
      {/* loaded once for its size and to warm the cache; every piece uses the same image */}
      <img src={url} alt="" className="hidden" onLoad={(e) => {
        const im = e.currentTarget; if (im.naturalWidth && im.naturalHeight) setAspect(im.naturalWidth / im.naturalHeight);
      }} />
      <div className="absolute inset-0 grid" style={{ gridTemplateColumns: `repeat(${PHOTO_COLS}, 1fr)`, gridTemplateRows: `repeat(${PHOTO_ROWS}, 1fr)` }}>
        {Array.from({ length: PHOTO_COLS * PHOTO_ROWS }, (_, i) => {
          const c = i % PHOTO_COLS, r = Math.floor(i / PHOTO_COLS);
          return placed.has(i) ? (
            <motion.div key={i} initial={{ opacity: 0, scale: 1.35, rotate: (c - r) % 2 ? 9 : -9 }}
              animate={{ opacity: 1, scale: 1, rotate: 0 }} transition={{ type: "spring", stiffness: 240, damping: 18 }}
              style={{ backgroundImage: `url(${url})`, backgroundSize: `${PHOTO_COLS * 100}% ${PHOTO_ROWS * 100}%`,
                       backgroundPosition: `${(c / (PHOTO_COLS - 1)) * 100}% ${(r / (PHOTO_ROWS - 1)) * 100}%` }} />
          ) : (
            <div key={i} className="border border-dashed border-white/12 grid place-items-center">
              <span className="play-display text-white/10 text-4xl">M</span>
            </div>
          );
        })}
      </div>
    </div>
  );
}
