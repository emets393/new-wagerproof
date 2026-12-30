-- Keep each engine's existing authorization, row lock, idempotency and grants.
-- Only change the per-agent daily manual budget. Weekly parlays stay separate.
DO $$
DECLARE
  signature regprocedure;
  definition text;
BEGIN
  FOREACH signature IN ARRAY ARRAY[
    'public.enqueue_manual_generation_run_v2(uuid,uuid,text)'::regprocedure,
    'public.enqueue_manual_generation_run_v3(uuid,uuid,boolean,text)'::regprocedure,
    'public.enqueue_manual_generation_run_v3_engine(uuid,uuid,boolean,text,boolean,text)'::regprocedure,
    'public.enqueue_manual_generation_run_v3_trigger(uuid,uuid,boolean,text,boolean,text)'::regprocedure
  ] LOOP
    definition := pg_get_functiondef(signature);
    IF position('IF v_daily_count >= 3 THEN' IN definition) = 0 THEN
      RAISE EXCEPTION 'Unexpected manual quota in %', signature;
    END IF;
    EXECUTE replace(replace(replace(definition,
      'IF v_daily_count >= 3 THEN', 'IF v_daily_count >= 5 THEN'),
      '(3 per day)', '(5 per day)'), '3/day manual cap', '5/day manual cap');
  END LOOP;
END $$;
