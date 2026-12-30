const leagues = {
  nfl: "americanfootball_nfl",
  cfb: "americanfootball_ncaaf",
  nba: "basketball_nba",
  ncaab: "basketball_ncaab",
  mlb: "baseball_mlb",
};
const game = ["h2h", "spreads", "totals"];
const half = ["h2h_h1", "spreads_h1", "totals_h1"];
const props: Record<string, string[]> = {
  nfl:
    "player_pass_tds player_pass_yds player_receptions player_reception_yds player_rush_yds player_anytime_td player_pass_attempts player_rush_attempts player_pass_completions"
      .split(" "),
  nba:
    "player_points player_rebounds player_assists player_threes player_blocks player_steals player_points_rebounds_assists player_points_rebounds player_points_assists player_rebounds_assists"
      .split(" "),
  mlb:
    "batter_home_runs batter_hits batter_total_bases batter_rbis batter_hits_runs_rbis batter_walks batter_strikeouts pitcher_strikeouts pitcher_hits_allowed pitcher_walks pitcher_outs"
      .split(" "),
};

export function marketsFor(sport: string, requested: unknown): string[] | null {
  if (
    !Object.hasOwn(leagues, sport) || !Array.isArray(requested) ||
    !requested.length || requested.length > 12
  ) return null;
  const allowed = [
    ...game,
    ...(sport === "cfb" || sport === "nfl" || sport === "nba" ? half : []),
    ...(props[sport] ?? []),
  ];
  if (!requested.every((m) => allowed.includes(m))) return null;
  // Populate all three period markets in the same event call.
  return [...new Set(requested.flatMap((m) => half.includes(m) ? half : [m]))];
}

const response = (status: string, code = 200, extra = {}) =>
  Response.json({ status, ...extra }, { status: code });
export async function handle(req: Request) {
  if (req.method !== "POST") return response("method", 405);
  const token = req.headers.get("Authorization")?.match(/^Bearer (\S+)$/i)?.[1];
  if (!token) return response("unauthorized", 401);
  try {
    const main = Deno.env.get("SUPABASE_URL")!;
    const internal = Deno.env.get("WATCHLIST_REFRESH_INTERNAL");
    const key = Deno.env.get("WATCHLIST_ODDS_API_KEY");
    let actor = "00000000-0000-0000-0000-000000000000";
    if (!internal || req.headers.get("x-refresh-token") !== internal) {
      const auth = await fetch(main + "/auth/v1/user", {
        headers: {
          apikey: Deno.env.get("SUPABASE_ANON_KEY")!,
          Authorization: "Bearer " + token,
        },
      });
      if (!auth.ok) return response("unauthorized", 401);
      const user = await auth.json();
      if (!user.id || user.is_anonymous) return response("unauthorized", 401);
      actor = user.id;
    }
    const body = await req.json().catch(() => null);
    const sport = body?.sport as keyof typeof leagues;
    const markets = marketsFor(sport, body?.markets);
    if (
      !markets || typeof body?.game !== "string" ||
      !/^[a-z0-9_-]{1,64}$/i.test(body.game)
    ) return response("invalid", 400);
    if (!key) return response("offline", 503);
    const db = Deno.env.get("CFB_SUPABASE_URL")!;
    const role = Deno.env.get("CFB_SUPABASE_SERVICE_KEY")!;
    async function rpc(name: string, data: unknown) {
      const result = await fetch(db + "/rest/v1/rpc/" + name, {
        method: "POST",
        headers: {
          apikey: role,
          Authorization: "Bearer " + role,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(data),
        signal: AbortSignal.timeout(5000),
      });
      if (!result.ok) {
        console.error(name, result.status);
        throw new Error("database");
      }
      return await result.json();
    }
    const claim = await rpc("claim_betslip_refresh", {
      p_sport: sport,
      p_game: body.game,
      p_actor: actor,
    });
    if (claim.status !== "claimed") return response(claim.status);
    const url = new URL(
      "https://api.the-odds-api.com/v4/sports/" + leagues[sport] + "/events/" +
        encodeURIComponent(claim.event) + "/odds",
    );
    url.search = new URLSearchParams({
      apiKey: key,
      regions: "us",
      bookmakers: "draftkings,fanduel,williamhill_us,fanatics",
      markets: markets.join(","),
      oddsFormat: "american",
      includeLinks: "true",
      includeSids: "true",
    }).toString();
    const res = await fetch(url, {
      signal: AbortSignal.timeout(6500),
      redirect: "error",
    });
    if (!res.ok) {
      console.warn("odds response", res.status);
      return response("provider", 502);
    }
    const payload = await res.json();
    if (
      payload.id !== claim.event || payload.sport_key !== leagues[sport] ||
      !Array.isArray(payload.bookmakers)
    ) return response("invalid_event", 502);
    const written = await rpc("save_betslip_event", {
      p_sport: sport,
      p_event: payload,
      p_markets: markets,
      p_stamp: claim.stamp,
    });
    return response("refreshed", 200, {
      written,
      credits: res.headers.get("x-requests-last"),
    });
  } catch {
    // Fetch exceptions can contain the provider URL, including its credential.
    return response("unavailable", 503);
  }
}
