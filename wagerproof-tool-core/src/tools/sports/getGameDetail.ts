// get_game_detail — deep dive on one matchup: the sport's full input row plus
// any Polymarket markets for that game. Ported from chat get_game_detail.ts.

import { slateDate } from "../../date.js";
import { readOnly, asOptString, asString, asSport, type Tool } from "../../types.js";

export const getGameDetail: Tool = {
  name: "get_game_detail",
  title: "Get game detail",
  scope: "global",
  annotations: readOnly("Get game detail"),
  description:
    "Get a detailed breakdown of one specific matchup: the full model + analytics " +
    "row for the game and any matching prediction-market (Polymarket) prices. For " +
    "CFB it also includes both teams' listed injuries (covers.com weekly report). " +
    "Use this when the user asks about a specific game (e.g. 'Lakers vs Celtics'). " +
    "Returns model estimates and market data for analysis, not betting advice.",
  inputSchema: {
    type: "object",
    properties: {
      sport: {
        type: "string",
        enum: ["nfl", "nba", "cfb", "ncaab", "mlb"],
        description: "The league.",
      },
      away_team: { type: "string", description: "Away team name (e.g. 'Lakers')." },
      home_team: { type: "string", description: "Home team name (e.g. 'Celtics')." },
      date: { type: "string", description: "Date YYYY-MM-DD (ET). Defaults to today." },
    },
    required: ["sport", "away_team", "home_team"],
    additionalProperties: false,
  },
  async execute(input, ctx) {
    const sport = asSport(input.sport);
    if (!sport) throw new Error("Invalid `sport`.");
    const date = asOptString(input.date) ?? ctx.today();
    const away = asString(input.away_team).toLowerCase();
    const home = asString(input.home_team).toLowerCase();
    const cfb = ctx.cfb;

    let games: Record<string, unknown>[] = [];
    switch (sport) {
      case "nba": {
        const { data, error } = await cfb.from("nba_input_values_view").select("*").eq("game_date", date);
        if (ctx.strictReads && error) throw Error(`Game lookup failed: ${error.message}`);
        games = data ?? [];
        break;
      }
      case "nfl": {
        // NFL reads the new model's weekly table nfl_slate_feed (lines from The
        // Odds API; predictions + lines in one row). Latest (season, week) =
        // current slate — anchor then filter.
        const { data: anchor, error: anchorError } = await cfb
          .from("nfl_slate_feed")
          .select("season, week")
          .order("season", { ascending: false })
          .order("week", { ascending: false })
          .limit(1)
          .maybeSingle();
        if (ctx.strictReads && anchorError) throw Error(`Anchor failed: ${anchorError.message}`);
        if (anchor) {
          const { data, error } = await cfb
            .from("nfl_slate_feed")
            .select("*")
            .eq("season", (anchor as Record<string, unknown>).season)
            .eq("week", (anchor as Record<string, unknown>).week);
          if (ctx.strictReads && error) throw Error(`Game lookup failed: ${error.message}`);
          games = data ?? [];
        }
        break;
      }
      case "cfb": {
        // CFB reads the new model's weekly table cfb_slate_feed (lines from The
        // Odds API). Latest (season, week) = current slate — anchor then filter.
        const { data: anchor, error: anchorError } = await cfb
          .from("cfb_slate_feed")
          .select("season, week")
          .order("season", { ascending: false })
          .order("week", { ascending: false })
          .limit(1)
          .maybeSingle();
        if (ctx.strictReads && anchorError) throw Error(`Anchor failed: ${anchorError.message}`);
        if (anchor) {
          const { data, error } = await cfb
            .from("cfb_slate_feed")
            .select("*")
            .eq("season", (anchor as Record<string, unknown>).season)
            .eq("week", (anchor as Record<string, unknown>).week);
          if (ctx.strictReads && error) throw Error(`Game lookup failed: ${error.message}`);
          games = data ?? [];
        }
        break;
      }
      case "ncaab": {
        const { data, error } = await cfb.from("v_cbb_input_values").select("*").eq("game_date_et", date);
        if (ctx.strictReads && error) throw Error(`Game lookup failed: ${error.message}`);
        games = data ?? [];
        break;
      }
      case "mlb": {
        const { data, error } = await cfb.from("mlb_games_today").select("*").eq("official_date", date);
        if (ctx.strictReads && error) throw Error(`Game lookup failed: ${error.message}`);
        games = data ?? [];
        break;
      }
    }

    const weekly = sport === "nfl" || sport === "cfb";
    const gameDay = (g: Record<string, unknown>) => slateDate(g.gameday ?? g.kickoff);
    if (ctx.strictReads && weekly && input.date) games = games.filter(g => gameDay(g) === date);

    const teamsOf = (g: Record<string, unknown>) => ({
      gAway: String(g.away_team ?? g.away_team_name ?? "").toLowerCase(),
      gHome: String(g.home_team ?? g.home_team_name ?? "").toLowerCase(),
    });
    const matches = (g: Record<string, unknown>, a: string, h: string) => {
      const { gAway, gHome } = teamsOf(g);
      if (ctx.strictReads && (!gAway || !gHome)) return false;
      return (
        (gAway.includes(a) || a.includes(gAway)) && (gHome.includes(h) || h.includes(gHome))
      );
    };

    // Swapped home/away still resolves — fall through so the enrichments
    // (Polymarket, CFB injuries) attach on that path too.
    const match = games.find((g) => matches(g, away, home)) ?? games.find((g) => matches(g, home, away));
    if (!match) {
      return {
        found: false,
        message: `No ${sport.toUpperCase()} game found matching ${input.away_team} @ ${input.home_team} on ${date}`,
      };
    }

    // Polymarket markets for this game (best-effort; non-critical).
    let polymarket: unknown = null;
    try {
      const awayName = String(match.away_team ?? match.away_team_name ?? "").toLowerCase();
      const { data } = await ctx.main
        .from("polymarket_markets")
        .select("*")
        .eq("league", sport)
        .ilike("game_key", `%${awayName}%`);
      if (data && data.length > 0) polymarket = data;
    } catch {
      /* non-critical */
    }

    // CFB: both teams' listed injuries (covers.com weekly report, resolved to
    // CFBD names at load). Best-effort — an empty list means UNREPORTED, not
    // healthy (CFB injury reporting is unmandated), so say so explicitly.
    let injuries: unknown = null;
    if (sport === "cfb") {
      try {
        const { data } = await cfb
          .from("cfb_injuries")
          .select("cfbd_team, player, pos, status, detail, reported")
          .eq("season", match.season as number)
          .eq("week", match.week as number)
          .in("cfbd_team", [String(match.home_team ?? ""), String(match.away_team ?? "")]);
        injuries = {
          note:
            "covers.com weekly report. CFB injury reporting is unmandated — a team " +
            "with no rows is UNREPORTED, not necessarily healthy.",
          listed: data ?? [],
        };
      } catch {
        /* non-critical */
      }
    }

    return { found: true, game: match, polymarket, injuries, sport, date: ctx.strictReads && weekly ? gameDay(match) ?? null : date };
  },
};
