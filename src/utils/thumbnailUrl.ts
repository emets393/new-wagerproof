/** A few widths only, so the same face or logo is fetched once however many places show it. */
const widthFor = (size: number) => (size <= 36 ? 128 : size <= 72 ? 224 : 448);

/**
 * The same picture at about the size it is shown (`size` in CSS pixels).
 * NFL photos are stored 3400px wide and ESPN logos 500px. Decoding dozens of
 * those for 36px circles is what made Outliers stutter. Unknown hosts pass through.
 */
export function thumbnailUrl(url: string, size: number): string {
  const width = widthFor(size);
  const nfl = /^(https:\/\/static\.www\.nfl\.com\/image\/upload\/)f_auto,q_auto(\/.+)$/.exec(url);
  if (nfl) return `${nfl[1]}f_auto,q_auto,w_${width}${nfl[2]}`;
  const espn = /^https:\/\/a\.espncdn\.com(\/i\/(?:teamlogos|headshots)\/[^?]+\.png)$/.exec(url);
  if (espn) return `https://a.espncdn.com/combiner/i?img=${espn[1]}&w=${width}`;
  return url;
}
