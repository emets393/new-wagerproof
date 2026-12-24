// Name suggestions for the phone. Forgiving on purpose: nobody should lose points for not knowing how to spell
// "Biakabutuka". Each typed word must match some word of the player's names/aliases: a prefix (best), anywhere
// inside, or within one or two typos of the start of the word.

function editDistance(a: string, b: string, cap: number): number {
  // Levenshtein with adjacent swaps, bailing out once every cell in a row exceeds cap
  const prev2: number[] = [], prev = Array.from({ length: b.length + 1 }, (_, j) => j);
  let cur: number[] = [];
  for (let i = 1; i <= a.length; i++) {
    cur = [i];
    let rowMin = i;
    for (let j = 1; j <= b.length; j++) {
      let v = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
      if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) v = Math.min(v, prev2[j - 2] + 1);
      cur[j] = v; rowMin = Math.min(rowMin, v);
    }
    if (rowMin > cap) return cap + 1;
    prev2.splice(0, prev2.length, ...prev); prev.splice(0, prev.length, ...cur);
  }
  return prev[b.length];
}

function wordScore(w: string, token: string): number {
  if (token.startsWith(w)) return 3;
  if (w.length >= 3 && token.includes(w)) return 2;
  if (w.length < 3) return 0;
  const cap = w.length >= 6 ? 2 : 1;
  // compare against the start of the token, allowing the typed word to be a little short or long
  // the closer spelling wins: one typo scores 1, two typos 0.5 ("woodsen" -> Woodson before Woodley)
  let best = cap + 1;
  for (const len of [w.length, w.length - 1, w.length + 1]) {
    if (len < 2 || len > token.length) continue;
    best = Math.min(best, editDistance(w, token.slice(0, len), cap));
  }
  return best > cap ? 0 : best <= 1 ? 1 : 0.5;
}

/** Score of a player's search text for the typed words; 0 = no match. */
export function matchScore(words: string[], search: string): number {
  const tokens = Array.from(new Set(search.split(" ").filter(Boolean)));
  let total = 0;
  for (const w of words) {
    let best = 0;
    for (const t of tokens) { best = Math.max(best, wordScore(w, t)); if (best === 3) break; }
    if (!best) return 0;
    total += best;
  }
  return total;
}
