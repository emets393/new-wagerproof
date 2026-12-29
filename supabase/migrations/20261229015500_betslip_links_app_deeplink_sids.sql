-- Mobile app betslips need MORE than the outcome id.
--
-- Fanatics' deep link carries deep_link_sub1={"legs":[{"eventId":...,
-- "marketId":...,"selectionId":...}]} -- three ids per leg. We stored only the
-- outcome sid (selectionId) and reverse-engineered the other two by parsing them
-- back out of the URL string. The Odds API returns sids at bookmaker, market AND
-- outcome level when includeSids=true, and sids are free, so capture all three.
-- The docs say outright that sids exist "to construct your own links to handle
-- variations in state or mobile app links" -- exactly this problem.
--
-- ⚠ Only Fanatics populates market_sid; DraftKings, FanDuel and Caesars return
-- null for it (matching the API docs' own example). Fanatics is also the only one
-- that NEEDS it. Do not treat a null market_sid as a capture failure.
alter table public.betslip_links
  add column if not exists event_sid  text,
  add column if not exists market_sid text;

comment on column public.betslip_links.event_sid is
  'Bookmaker''s own EVENT id (Odds API bookmaker.sid). Needed to build app deep links -- e.g. Fanatics requires eventId + marketId + selectionId per leg.';
comment on column public.betslip_links.market_sid is
  'Bookmaker''s own MARKET id (Odds API market.sid). Only Fanatics returns this; the other three books send null and do not need it.';

-- ⛔ DROP + CREATE, not CREATE OR REPLACE: replace cannot insert a column into the
-- middle of a view's column list ("cannot change name of view column").
drop view if exists public.betslip_links_live;

create view public.betslip_links_live
with (security_invoker = on) as
select sport, game_id, player, bookmaker_key, bookmaker_title, market, selection,
       point, price, link, sid, event_sid, market_sid, event_link, oddsapi_event_id,
       commence_time, book_last_update, updated_at
from public.betslip_links
where commence_time > now()          -- pre-game only; the sid is dead after kickoff
  and link_is_template = false;      -- {state}/{pickType} placeholders are dead hosts

comment on view public.betslip_links_live is
  'Clients read THIS, not betslip_links. Guarantees pre-game only (a sid dies at kickoff) and ready-to-open links only (no {placeholder} templates). Carries all three bookmaker ids (event_sid/market_sid/sid) for app deep-link payloads. security_invoker so the base table''s RLS still applies.';

grant select on public.betslip_links_live to anon, authenticated;
