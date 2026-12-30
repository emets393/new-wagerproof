-- Run on CFB after the Watchlist migrations. All fixtures are rolled back.
begin;
do $$
declare
  c jsonb;
  payload jsonb;
  stamp timestamptz := clock_timestamp();
  n integer;
begin
  insert into betslip_event_map values('cfb','test-half','test-eid',now()+interval '2 hours');
  c := claim_betslip_refresh('cfb','test-half',gen_random_uuid());
  if c->>'status' <> 'claimed' or
     claim_betslip_refresh('cfb','test-half',gen_random_uuid())->>'status' <> 'cached' then
    raise exception 'shared cooldown failed';
  end if;
  payload := jsonb_build_object('id','test-eid','commence_time',now()+interval '2 hours','bookmakers',
    '[{"key":"draftkings","markets":[
      {"key":"totals_h1","outcomes":[{"name":"Over","point":21.5,"price":-110,"link":"https://sportsbook.draftkings.com/?outcomes=abc","sid":"abc"}]},
      {"key":"totals","outcomes":[{"name":"Over","point":41.5,"price":-110,"link":"https://sportsbook.draftkings.com/?outcomes=def","sid":"def"}]}
    ]}]'::jsonb);
  n := save_betslip_event('cfb',payload,array['totals_h1'],stamp);
  if n<>1 or not exists(select from betslip_links_live where game_id='test-half' and market='totals_h1' and point=21.5) then
    raise exception 'wrong market';
  end if;
  perform save_betslip_event('cfb',payload,array['totals'],stamp);
  perform save_betslip_event('cfb',payload || '{"bookmakers":[]}'::jsonb,array['totals_h1'],clock_timestamp());
  if exists(select from betslip_links where game_id='test-half' and market='totals_h1')
    or not exists(select from betslip_links where game_id='test-half' and market='totals') then
    raise exception 'withdrawal changed other markets';
  end if;
  if has_function_privilege('anon','public.claim_betslip_refresh(text,text,uuid)','EXECUTE')
    or has_function_privilege('authenticated','public.save_betslip_event(text,jsonb,text[],timestamptz)','EXECUTE') then
    raise exception 'unexpected client write access';
  end if;
end $$;
rollback;
