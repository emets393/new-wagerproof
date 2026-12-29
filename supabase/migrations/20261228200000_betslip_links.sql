-- Betslip deep links from The Odds API (includeLinks=true), keyed to OUR game_id
-- so clients read (sport, game_id) and never call The Odds API themselves.
-- Written by research/betslip/fetch_betslip_links.py -- see research/betslip/README.md.
--
-- ⛔ Applied to the CFB project (jpxnjuwglavsjbgbasnl), NOT main: it joins the
-- slate/prediction tables that live there.
--
-- Why server-side at all: the web bundle's VITE_THE_ODDS_API_KEY is readable by
-- every visitor, and neither native app has an Odds API client.
create table if not exists public.betslip_links (
  sport             text        not null,            -- nfl | cfb | nba | ncaab | mlb
  game_id           text        not null,            -- OUR id, exactly as the client feeds key on it
  bookmaker_key     text        not null,            -- draftkings | fanduel | betmgm | williamhill_us | betrivers | fanatics
  market            text        not null,            -- h2h | spreads | totals
  selection         text        not null,            -- home | away (h2h/spreads) ; over | under (totals)
  bookmaker_title   text,
  point             numeric,                         -- spread/total AT THE BOOK NOW, not the pick's line
  price             integer,                         -- american odds
  link              text        not null,            -- prefilled betslip URL -- a row exists only if this does
  sid               text,                            -- bookmaker outcome id, for building state/app links later
  event_link        text,                            -- book's event page, fallback target
  oddsapi_event_id  text        not null,
  commence_time     timestamptz,
  book_last_update  timestamptz,
  updated_at        timestamptz not null default now(),
  constraint betslip_links_pkey primary key (sport, game_id, bookmaker_key, market, selection),
  constraint betslip_links_market_chk    check (market    in ('h2h','spreads','totals')),
  constraint betslip_links_selection_chk check (selection in ('home','away','over','under'))
);

comment on table public.betslip_links is
  'Prefilled sportsbook betslip links per (sport, game, book, market, side). Refreshed every 15 min by research/betslip/fetch_betslip_links.py. point/price are the book''s CURRENT numbers -- a link cannot point at a stale line, so clients must display point/price from this row, not the pick''s stored line.';

create index if not exists betslip_links_updated_idx   on public.betslip_links (updated_at desc);
create index if not exists betslip_links_commence_idx  on public.betslip_links (commence_time);

alter table public.betslip_links enable row level security;

-- Public odds data: readable signed-out and signed-in alike. Whether the BUTTON
-- is Pro-gated is a UI decision, not a row-visibility one.
drop policy if exists betslip_links_read_anon on public.betslip_links;
create policy betslip_links_read_anon on public.betslip_links
  for select to anon, authenticated using (true);

grant select on public.betslip_links to anon, authenticated;

-- BetMGM and BetRivers return TEMPLATED links with placeholders the integrator
-- must fill: BetMGM needs {state}; BetRivers needs {state}, {pickType} and
-- {wagerAmount}. DraftKings, FanDuel, Caesars and Fanatics return ready URLs.
-- A client that opens a templated link unsubstituted sends the user to a dead
-- host ("sports.{state}.betmgm.com" does not resolve), so this is a column
-- rather than something every caller has to sniff for.
alter table public.betslip_links
  add column if not exists link_is_template boolean
  generated always as (link like '%{%') stored;

comment on column public.betslip_links.link_is_template is
  'true = link still contains {placeholders} and must NOT be opened as-is. Fill {state} (and BetRivers'' {pickType}/{wagerAmount}) first, or hide the book.';

create index if not exists betslip_links_ready_idx
  on public.betslip_links (sport, game_id) where link_is_template = false;
