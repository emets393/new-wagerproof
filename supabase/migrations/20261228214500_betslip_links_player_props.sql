-- Player props share betslip_links rather than getting their own table: the app's
-- prop tables already use The Odds API's own market keys verbatim
-- (player_points, player_rebounds, batter_hits, pitcher_outs, ...), so no mapping
-- layer is needed and clients keep a single query shape.
--
-- `player` is '' for game lines and the player name for props, so it sits in the
-- primary key without the NULL-in-PK problem.
--
-- ⛔ `point` stays OUT of the key on purpose. For props it is volatile exactly as
-- it is for game lines (a line moves, the row updates). Putting it in the key
-- would turn every line move into a NEW row and leave the old one behind as a
-- stale button. MLB's alternate ladders therefore collapse to the main line,
-- which is what a betslip button wants; line-shopping a ladder is a different
-- feature. The collector resolves a same-key collision by keeping the line
-- priced closest to standard -110 juice (0.9% of prop rows on 2026-12-28).
alter table public.betslip_links
  add column if not exists player text not null default '';

comment on column public.betslip_links.player is
  'Player name as the book reports it (Odds API outcome.description). Empty string for game lines (h2h/spreads/totals).';

alter table public.betslip_links drop constraint if exists betslip_links_pkey;
alter table public.betslip_links
  add constraint betslip_links_pkey
  primary key (sport, game_id, bookmaker_key, market, selection, player);

-- Props reuse the over/under vocabulary (anytime-TD style Yes/No is normalised to
-- over/under by the collector so clients keep ONE selection vocabulary).
-- ⛔ MLB prop markets are batter_* / pitcher_*, NOT player_* -- a check listing
-- only player_* silently rejects every MLB prop row.
alter table public.betslip_links drop constraint if exists betslip_links_market_chk;
alter table public.betslip_links
  add constraint betslip_links_market_chk
  check (market in ('h2h','spreads','totals')
         or market like 'player\_%'
         or market like 'batter\_%'
         or market like 'pitcher\_%');

-- Prop boards are read per player as well as per game.
create index if not exists betslip_links_player_idx
  on public.betslip_links (sport, game_id, player) where player <> '';
