// Read-only probe: build today's NBA + NCAAB agent payloads with the worktree code
// and show what survives compaction. No writes, no LLM.
import { createClient } from '@supabase/supabase-js';
import { fetchGamesForSport } from '../src/shared/agentGameHelpers';
import { compactDeepFetch } from '../src/loop/compactDeepFetch';

const cfb = createClient(process.env.CFB_URL!, process.env.CFB_KEY!, { auth: { persistSession: false } });
const today = process.env.TARGET_DATE!;

async function main() {
  for (const sport of ['nba', 'ncaab']) {
    const { formattedGames } = await fetchGamesForSport(cfb, cfb, sport, today, 'legacy');
    const fg = formattedGames as Record<string, unknown>[];
    const n = (k: string) => fg.filter((g) => g[k] != null).length;
    const nFH = fg.filter((g) => ((g.vegas_lines as Record<string, unknown>)?.first_half) != null).length;
    const nMFH = fg.filter((g) => ((g.model_predictions as Record<string, unknown> | null)?.first_half) != null).length;
    console.log(`\n=== ${sport.toUpperCase()} ${today}: ${fg.length} games | signals ${n('signals')} | public_betting ${n('public_betting')} | 1H lines ${nFH} | 1H model ${nMFH}`);
    for (const g of fg) {
      const brief = g.signals_brief as string[] | null;
      const pb = g.public_betting as Record<string, unknown> | null;
      const reads = (pb?.reads as string[] | undefined) ?? [];
      const mp = g.model_predictions as Record<string, unknown> | null;
      const fh = mp?.first_half as Record<string, unknown> | null;
      if (brief || reads.length || fh?.spread_tier === 'bet') {
        console.log(`\n- ${g.matchup}`);
        for (const b of brief ?? []) console.log(`    signal: ${b}`);
        for (const r of reads) console.log(`    public: ${r}`);
        if (fh) console.log(`    1H model: spread ${fh.spread_pick ?? '-'} [${fh.spread_tier}] gap ${fh.spread_edge}; total ${fh.total_pick ?? '-'} [${fh.total_tier}]`);
        if (mp?.predicted_h1_spread) console.log(`    slate model_pick would read: ${mp.predicted_h1_spread} (1H)`);
      }
    }
    // Compaction check on the first game with signals: do the records survive get_signals?
    const withSig = fg.find((g) => g.signals != null);
    if (withSig) {
      const out = compactDeepFetch('get_signals', { tool: 'get_signals', games: [{ game_id: withSig.game_id, matchup: withSig.matchup, signals: withSig.signals, signals_brief: withSig.signals_brief }] });
      console.log(`\n  get_signals compacted (${out.length} chars):\n  ${out.slice(0, 1800)}`);
    }
    const withPb = fg.find((g) => g.public_betting != null);
    if (withPb) {
      const out = compactDeepFetch('get_public_betting', { tool: 'get_public_betting', games: [{ game_id: withPb.game_id, matchup: withPb.matchup, public_betting: withPb.public_betting }] });
      console.log(`\n  get_public_betting compacted (${out.length} chars):\n  ${out.slice(0, 1200)}`);
    }
  }
}
main().catch((e) => { console.error(e); process.exit(1); });
