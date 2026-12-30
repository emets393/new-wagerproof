import { handle, marketsFor } from "./handler.ts";

function check(ok: boolean) {
  if (!ok) throw new Error("Watchlist refresh assertion failed");
}

Deno.test("expand supported halves once, cap queries and reject arbitrary markets", () => {
  for (const sport of ["cfb", "nfl", "nba"]) {
    check(
      marketsFor(sport, ["totals_h1", "spreads_h1"])?.join() ===
        "h2h_h1,spreads_h1,totals_h1",
    );
  }
  check(marketsFor("mlb", ["totals_h1"]) === null);
  check(marketsFor("nfl", ["player_rebounds"]) === null);
  check(marketsFor("nba", ["player_assists"])?.length === 1);
  check(
    marketsFor("nba", ["player_assists", "spreads_h1"])?.join() ===
      "player_assists,h2h_h1,spreads_h1,totals_h1",
  );
  check(marketsFor("cfb", ["totals", "team_totals"]) === null);
  check(marketsFor("cfb", ["totals,h2h"]) === null);
  check(marketsFor("bad", ["totals"]) === null);
  check(marketsFor("nba", Array(13).fill("totals")) === null);
});

Deno.test("no auth, no work", async () => {
  check(
    (await handle(new Request("https://example.org", { method: "POST" })))
      .status === 401,
  );
  check((await handle(new Request("https://example.org"))).status === 405);
});
