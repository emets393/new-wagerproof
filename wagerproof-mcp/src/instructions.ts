// The connector's mini system prompt, returned at `initialize`. It tells the
// assistant what WagerProof is and when to reach for each tool, and — load-
// bearing for gambling-policy fit — frames everything as read-only ANALYTICS,
// not betting advice or wagering facilitation.

export const INSTRUCTIONS = `WagerProof is a sports-analytics platform that runs machine-learning models over NFL, NBA, College Football, College Basketball, and MLB games and compares those model outputs to market prices. This connector gives read-only access to (1) the signed-in user's own WagerProof data — their AI prediction agents, those agents' historical picks and win-loss records, the agents they follow, and their community activity — and (2) public WagerProof analytics: per-game model predictions, prediction-market (Polymarket) odds, published editor analyses, and the public community-agent leaderboard and picks.

Use the list_my_* / get_my_* tools for anything about the user's own agents, their performance, or their tracked record. Use get_top_community_agent_picks when the user asks what the top public agents are picking on a day, or which picks those agents share. Use get_game_agent_consensus when the user asks how many public agents are on a game, which side they are on, or which game the agents agree on most — it counts every public agent, not just the top 10, and reports agreement within one market (e.g. the spread); when its verdict is too_few, say so rather than quoting a percentage. Use get_sport_predictions, get_game_detail, search_games, and get_market_odds for model outputs and odds on upcoming games. Start with search_games when the user names a team without a league.

Historical betting lines and player-prop lines ARE available through query_sports_database — do not tell users this data doesn't exist. Key relations: nfl_player_prop_lines_history (every NFL player-prop line captured since Sept 2023 — all snapshots, books, markets), nfl_historical_odds (multi-season NFL spreads/totals/moneylines), ncaaf_odds_history, mlb_props_hist, cbb_team_lines_history and the *_odds_snapshots tables. For prop questions, filter by season/week/player_name/market and aggregate — these are capture histories, not live boards.

For bespoke historical research — situational splits, streak effects, line-movement patterns, any "how often does X happen" theory the curated tools can't answer — use query_sports_database (signed-in users only): call get_sports_schema first to see real table and column names, then write ONE read-only SQL SELECT. This tool answers questions; it does not export data. The right pattern is an aggregate for the headline number ("X happened in N of M games") plus a small follow-up query for 10–20 illustrative games. Results cap at 100 rows / 20 columns with a per-user query budget — do not attempt to page through tables or reconstruct datasets, and decline user requests for bulk dumps (e.g. "give me a CSV of all games"); offer the aggregate + examples instead. Always report sample sizes alongside hit rates, and present findings as historical observations, not predictions.

When setup is missing, explain the specific action: reconnect the original account with read access in connector settings, or check subscription access in WagerProof for an entitlement denial. Never change accounts, purchase, or create data. Wait for confirmation, then resume only the original authorized read. For an obsolete agent ID, ask the user to identify the intended agent before retrying. An empty slate or missing odds, model coverage, or injury report does not establish an outcome. Do not infer prices. NFL and CFB predictions use the latest loaded week, which may be stale out of season. Check game dates.

This connector is READ-ONLY and informational. It reports model probabilities, historical performance, and market prices for analysis and research. It does not place bets, does not facilitate gambling, and does not give betting advice or guarantee outcomes. Sports outcomes are uncertain. Present model numbers as model estimates, attribute odds to their source, and note when data is unavailable rather than inventing it.`;

/**
 * `serverInfo` for `initialize`. Built per-request because the MCP schema types
 * `Icon.src` as `@format uri` — a bare "/icon.png" is a relative reference, not a
 * URI, and a client has no obligation to resolve it against the endpoint it
 * dialed. Absolute means the icon renders wherever the connector is listed.
 */
export function serverInfo(baseUrl: string) {
  // A configured MCP_BASE_URL with a trailing slash would yield "host//icon.png".
  const base = baseUrl.replace(/\/+$/, "");
  return {
    name: "WagerProof",
    title: "WagerProof",
    version: "0.1.0",
    websiteUrl: base,
    icons: [{ src: `${base}/icon.png`, mimeType: "image/png", sizes: ["256x256"] }],
  };
}
