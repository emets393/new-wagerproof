-- Michigan trivia party game ("/play" on the website): Kahoot-style lobby, TV host screen + phones.
-- Applied with: python play_load.py (same Management API path as schema.sql). Lives on the CFB Supabase project
-- next to the mich_* trivia tables it serves questions from (mich_next_question).
--
-- Flow: lobby -> pick (last place picks a game type, every 2 rounds) -> video (round intro clip) ->
--       question -> reveal -> question ... (3 per round) -> video (next round) ... -> finished after round 10.
-- The HOST client (the TV laptop) drives phase changes; the SERVER owns the clock (phase_ends_at), scoring and
-- answers, so a phone can't answer late, see the answer key, or score itself.

-- ── Tables ─────────────────────────────────────────────────────────────────────────────────────────
create table if not exists public.mich_play_lobbies (
  id uuid primary key default gen_random_uuid(),
  code text unique not null,                     -- 4 letters typed or scanned on phones
  family_key text not null,                      -- the host device id: the no-repeat history key for questions
  season_from int not null, season_to int not null,
  phase text not null default 'lobby',           -- lobby | pick | video | rules | question | reveal | finished
  round int not null default 0, q_index int not null default 0,
  game_type text, picker_id uuid, video int,
  phase_started_at timestamptz not null default now(),
  phase_ends_at timestamptz,                     -- question deadline / pick deadline; moved to now() when all answered
  question jsonb,                                -- what screens may show (no answer key)
  reveal jsonb,                                  -- answer + every player's result, filled at close
  created_at timestamptz not null default now()
);
create table if not exists public.mich_play_players (
  id uuid primary key default gen_random_uuid(),
  lobby_id uuid not null references public.mich_play_lobbies(id) on delete cascade,
  nickname text not null, color int not null default 0,
  score int not null default 0,
  joined_at timestamptz not null default now(),
  last_seen timestamptz not null default now()   -- phone heartbeat: only connected players hold a question open
);
create index if not exists mich_play_players_lobby on public.mich_play_players (lobby_id);
create table if not exists public.mich_play_answers (
  lobby_id uuid not null references public.mich_play_lobbies(id) on delete cascade,
  round int not null, q_index int not null,
  player_id uuid not null references public.mich_play_players(id) on delete cascade,
  picks jsonb not null default '[]',             -- single-answer games: one pick; list games: every pick
  is_final boolean not null default false,
  hints int not null default 0, points int not null default 0, correct int not null default 0,
  updated_at timestamptz not null default now(),
  primary key (lobby_id, round, q_index, player_id)
);
-- the game the picker has tapped but not started yet, so the TV can point the coach at it live
alter table public.mich_play_lobbies add column if not exists pick_preview text;
-- the host is a PLAYER who tapped "I'm the host" on their phone; the laptop only displays the game
alter table public.mich_play_lobbies add column if not exists host_player_id uuid;
-- set while paused; clocks are shifted forward by the pause length on resume
alter table public.mich_play_lobbies add column if not exists paused_at timestamptz;
-- Hear the Call audio lives on the TV laptop, not the site; the TV says whether it has the clips loaded
alter table public.mich_play_lobbies add column if not exists calls_ready boolean not null default false;
-- bumped by the host's "Play again"; the TV replays the clip whenever it changes
alter table public.mich_play_lobbies add column if not exists call_replays int not null default 0;
-- players this phone has already been hinted, so every press of Hint points at someone new
alter table public.mich_play_answers add column if not exists hinted int[] not null default '{}';
alter table public.mich_play_answers add column if not exists gave_up boolean not null default false;
-- Private: the full question (with answer) and the host/seat secrets. RLS on, no policies -> clients can't read.
create table if not exists public.mich_play_keys (
  lobby_id uuid not null references public.mich_play_lobbies(id) on delete cascade,
  round int not null, q_index int not null, game_type text, payload jsonb, time_limit int,
  primary key (lobby_id, round, q_index)
);
create table if not exists public.mich_play_secrets (
  id uuid primary key,                           -- lobby id (host key) or player id (seat key)
  secret uuid not null default gen_random_uuid()
);

alter table public.mich_play_lobbies enable row level security;
alter table public.mich_play_players enable row level security;
alter table public.mich_play_answers enable row level security;
alter table public.mich_play_keys enable row level security;
alter table public.mich_play_secrets enable row level security;
do $$ declare t text; begin
  foreach t in array array['mich_play_lobbies','mich_play_players','mich_play_answers'] loop
    execute format('drop policy if exists "public read" on public.%I', t);
    execute format('create policy "public read" on public.%I for select using (true)', t);
    -- live updates to every screen
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- ── Helpers ────────────────────────────────────────────────────────────────────────────────────────
create or replace function public.play_now() returns timestamptz language sql stable as $$ select now() $$;

create or replace function public.play_time_limit(p_game text) returns int language sql immutable as $$
  select case p_game when 'season_trivia' then 20 when 'hear_the_call' then 50 when 'guess_player' then 60
                     when 'photo_puzzle' then 45
                     when 'name_them_all' then 60
                     when 'guess_season' then 90
                     when 'best_at_number' then 60 when 'top5' then 60 else 45 end
$$;

create or replace function public._play_secret_ok(p_id uuid, p_secret uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.mich_play_secrets where id = p_id and secret = p_secret)
$$;

-- What the screens may see for a question: everything except the answer.
create or replace function public._play_public(p_game text, p jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c jsonb; s record;
begin
  if p_game = 'season_trivia' then
    return jsonb_build_object('question', p->'question', 'kind', p->'kind', 'choices', p->'choices');
  elsif p_game = 'hear_the_call' then
    -- call_id is the bleeped clip the TV plays; the clean one is only played at the reveal
    return jsonb_build_object('question', p->'question', 'choices', p->'choices', 'call_id', p->'call_id');
  elsif p_game = 'photo_puzzle' then
    -- the TV uncovers the pieces on its own clock (PHOTO_PIECES in tv.tsx); the photo itself is not a secret
    return jsonb_build_object('question', p->'question', 'photo_id', p->'photo_id');
  elsif p_game = 'guess_player' then
    c := p->'clues';
    -- the order the owner designed: position + his real Michigan years, hometown (map), jersey, draft, other NFL teams
    return jsonb_build_object('question', p->'question', 'clues', jsonb_path_query_array(jsonb_build_array(
      jsonb_build_object('label', 'Position · years at Michigan', 'value', format('%s · %s', c->>'clue1_position',
                         case when c->>'clue1_window_start' = c->>'clue1_window_end' then c->>'clue1_window_start'
                              else (c->>'clue1_window_start') || '–' || (c->>'clue1_window_end') end)),
      case when c->>'clue2_city' is not null then jsonb_build_object('label', 'Hometown',
           'value', concat_ws(', ', c->>'clue2_city', c->>'clue2_state'),
           'detail', c->>'clue2_high_school', 'lat', c->'clue2_lat', 'lon', c->'clue2_lon') end,
      jsonb_build_object('label', 'Jersey', 'value',
                         (select string_agg('#' || j, ' / ') from jsonb_array_elements_text(c->'clue3_jerseys') j)),
      jsonb_build_object('label', 'NFL draft', 'value', case when (c->>'clue4_drafted')::boolean
                         then format('%s · Round %s · %s', c->>'clue4_draft_team', c->>'clue4_draft_round', c->>'clue4_draft_year')
                         else 'Undrafted' end, 'detail', c->>'clue4_note'),
      jsonb_build_object('label', 'Other NFL teams', 'value', coalesce(
                         (select string_agg(t, ' · ') from jsonb_array_elements_text(c->'clue5_other_nfl_teams') t), 'None'))
    ), '$[*] ? (@ != null)'));
  elsif p_game = 'guess_stat_line' then
    return (p - 'answer' - 'answer_player_id' - 'answer_season' - 'tier' - 'hint_jersey' - 'game' - 'seed'
              - 'season_from' - 'season_to');
  elsif p_game = 'guess_season' then
    -- "Name That Lineup" (owner change 2026-12-14): the season is GIVEN, players name the starters. Spots keep
    -- their array position as 'i' so a right answer can be checked off on the right circle.
    return jsonb_build_object('question', format('Name the %s starters', p->>'answer_season'),
      'season', p->'answer_season',
      'spots', (select jsonb_agg((sp - 'player' - 'player_id' - 'jersey' - 'draft_year' - 'starts' - 'label')
                                 || jsonb_build_object('i', i - 1) order by i)
                  from jsonb_array_elements(p->'spots') with ordinality t(sp, i)));
  elsif p_game = 'the_game' then
    return jsonb_build_object('question', p->'question', 'location', p->'location', 'michigan', p->'michigan',
                              'ohio_state', p->'ohio_state', 'hints', p->'hints', 'quarters', p->'quarters');
  elsif p_game = 'name_them_all' then
    return jsonb_build_object('question', p->'question', 'jersey', p->'jersey',
                              'total', jsonb_array_length(p->'answers'));
  elsif p_game = 'best_at_number' then
    return jsonb_build_object('question', p->'question', 'jersey', p->'jersey', 'board_size', p->'board_size',
      'slots', (select jsonb_agg(jsonb_build_object('rank', b->'rank', 'score', b->'score')) from jsonb_array_elements(p->'board') b));
  else -- top5
    return jsonb_build_object('question', p->'question', 'kind', p->'kind',
      'slots', (select jsonb_agg(b - 'player' - 'player_id') from jsonb_array_elements(p->'board') b));
  end if;
end $$;

-- Every player id that is a right answer, with the board rank it fills (lists) or 1 (single answer).
create or replace function public._play_right_ids(p_game text, p jsonb) returns table(player_id int, rank int)
language sql immutable as $$
  select (p->>'answer_player_id')::int, 1 where p_game in ('guess_player', 'guess_stat_line', 'photo_puzzle')
  union all
  select (a->>'player_id')::int, 1 from jsonb_array_elements(case when p_game = 'name_them_all' then p->'answers' else '[]' end) a
  union
  select (sp->>'player_id')::int, 1 from jsonb_array_elements(case when p_game = 'guess_season' then p->'spots' else '[]' end) sp
   where sp->>'player_id' is not null
  union all
  select (b->>'player_id')::int, (b->>'rank')::int
    from jsonb_array_elements(case when p_game in ('best_at_number', 'top5') then p->'board' else '[]' end) b
$$;

-- Open the next question of the current round (called from video or reveal).
create or replace function public._play_open(p_lobby uuid) returns void
language plpgsql security definer set search_path = public as $$
declare l public.mich_play_lobbies; p jsonb; g text; lim int; tries int := 0;
begin
  select * into l from public.mich_play_lobbies where id = p_lobby for update;
  g := l.game_type;
  loop
    p := public.mich_next_question(g, l.family_key, l.season_from, l.season_to, null);
    exit when not (p ? 'error');
    tries := tries + 1;
    -- this game has nothing in the chosen seasons (The Game over 2 seasons): fall back to Season Trivia
    if tries > 1 then raise exception 'no questions available for % in %-%', g, l.season_from, l.season_to; end if;
    g := 'season_trivia';
  end loop;
  lim := public.play_time_limit(g);
  insert into public.mich_play_keys (lobby_id, round, q_index, game_type, payload, time_limit)
  values (p_lobby, l.round, l.q_index + 1, g, p, lim)
  on conflict (lobby_id, round, q_index) do update set game_type = excluded.game_type, payload = excluded.payload,
                                                     time_limit = excluded.time_limit;
  update public.mich_play_lobbies
     set phase = 'question', q_index = l.q_index + 1, reveal = null,
         question = public._play_public(g, p) || jsonb_build_object('game_type', g, 'time_limit', lim,
                    'round', l.round, 'q_index', l.q_index + 1),
         phase_started_at = now(), phase_ends_at = now() + make_interval(secs => lim)
   where id = p_lobby;
end $$;

-- ── Lobby ──────────────────────────────────────────────────────────────────────────────────────────
create or replace function public.play_create(p_family text, p_from int default 2000, p_to int default 2025)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_code text; v_id uuid; v_secret uuid; i int := 0;
begin
  loop
    v_code := (select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ', 1 + floor(random() * 24)::int, 1), '')
                 from generate_series(1, 4));
    begin
      insert into public.mich_play_lobbies (code, family_key, season_from, season_to)
      values (v_code, coalesce(nullif(p_family, ''), 'family'), greatest(coalesce(p_from, 2000), 1986),
              least(coalesce(p_to, 2025), 2025))
      returning id into v_id;
      exit;
    exception when unique_violation then
      i := i + 1; if i > 20 then raise; end if;
    end;
  end loop;
  insert into public.mich_play_secrets (id) values (v_id) returning secret into v_secret;
  return jsonb_build_object('lobby_id', v_id, 'code', v_code, 'host_key', v_secret);
end $$;

create or replace function public.play_set_range(p_lobby uuid, p_host uuid, p_from int, p_to int) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._play_secret_ok(p_lobby, p_host) then raise exception 'not the host'; end if;
  update public.mich_play_lobbies set season_from = greatest(p_from, 1986), season_to = least(p_to, 2025)
   where id = p_lobby and phase = 'lobby';
end $$;

create or replace function public.play_join(p_code text, p_nickname text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare l public.mich_play_lobbies; v_name text := left(btrim(p_nickname), 16); v_pid uuid; v_secret uuid;
begin
  select * into l from public.mich_play_lobbies where code = upper(btrim(p_code)) and phase <> 'finished'
   order by created_at desc limit 1;
  if l.id is null then raise exception 'No game with code %', upper(btrim(p_code)); end if;
  if v_name = '' then raise exception 'Enter a name'; end if;
  if exists (select 1 from public.mich_play_players where lobby_id = l.id and lower(nickname) = lower(v_name)) then
    raise exception '% is already taken in this game', v_name;
  end if;
  insert into public.mich_play_players (lobby_id, nickname, color)
  values (l.id, v_name, (select count(*) from public.mich_play_players where lobby_id = l.id) % 8)
  returning id into v_pid;
  insert into public.mich_play_secrets (id) values (v_pid) returning secret into v_secret;
  return jsonb_build_object('lobby_id', l.id, 'player_id', v_pid, 'seat_key', v_secret, 'code', l.code);
end $$;

create or replace function public.play_heartbeat(p_player uuid, p_seat uuid) returns void
language sql security definer set search_path = public as $$
  update public.mich_play_players set last_seen = now()
   where id = p_player and public._play_secret_ok(p_player, p_seat)
$$;

create or replace function public.play_start(p_lobby uuid, p_host uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._play_secret_ok(p_lobby, p_host) then raise exception 'not the host'; end if;
  if not exists (select 1 from public.mich_play_players where lobby_id = p_lobby) then
    raise exception 'Nobody has joined yet';
  end if;
  update public.mich_play_lobbies   -- round 1: the host picks (nobody is in last place yet)
     set phase = 'pick', round = 1, q_index = 0, picker_id = null, game_type = null, pick_preview = null,
         phase_started_at = now(), phase_ends_at = null      -- no clock: the host is standing at the TV
   where id = p_lobby and phase = 'lobby';
end $$;

-- Last place picks the game type (round 1: the host). The host can always pick, which also covers a picker
-- who walked away: the TV auto-picks at the deadline.
create or replace function public.play_pick(p_lobby uuid, p_game text, p_host uuid default null,
                                            p_player uuid default null, p_seat uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare l public.mich_play_lobbies;
begin
  select * into l from public.mich_play_lobbies where id = p_lobby for update;
  if l.phase <> 'pick' then raise exception 'not picking right now'; end if;
  if p_game not in ('guess_player', 'guess_stat_line', 'guess_season', 'the_game', 'season_trivia',
                    'name_them_all', 'best_at_number', 'top5', 'hear_the_call', 'photo_puzzle') then raise exception 'unknown game %', p_game; end if;
  if not (public._play_secret_ok(p_lobby, coalesce(p_host, '00000000-0000-0000-0000-000000000000'))
          or (p_player = l.picker_id and public._play_secret_ok(p_player, p_seat))) then
    raise exception 'not your pick';
  end if;
  update public.mich_play_lobbies
     set game_type = p_game, phase = 'video', video = l.round - 1, pick_preview = null,   -- clients take it mod their clip count
         phase_started_at = now(), phase_ends_at = now() + interval '12 seconds'
   where id = p_lobby;
end $$;

-- The picker tapped a game (not started yet): show it on the TV. Same permission as play_pick.
create or replace function public.play_preview(p_lobby uuid, p_game text, p_host uuid default null,
                                               p_player uuid default null, p_seat uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare l public.mich_play_lobbies;
begin
  select * into l from public.mich_play_lobbies where id = p_lobby;
  if l.phase <> 'pick' then return; end if;
  if not (public._play_secret_ok(p_lobby, coalesce(p_host, '00000000-0000-0000-0000-000000000000'))
          or (p_player = l.picker_id and public._play_secret_ok(p_player, p_seat))) then
    raise exception 'not your pick';
  end if;
  update public.mich_play_lobbies set pick_preview = p_game where id = p_lobby;
end $$;

-- The TV (lobby key) says whether this laptop has the Hear the Call clips. Pickers can't choose the game without them.
create or replace function public.play_set_calls(p_lobby uuid, p_host uuid, p_ready boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._play_secret_ok(p_lobby, p_host) then raise exception 'not the host'; end if;
  update public.mich_play_lobbies set calls_ready = p_ready where id = p_lobby and calls_ready is distinct from p_ready;
end $$;

-- "Play again" on Hear the Call, from the TV or the host's phone (through play_host)
create or replace function public.play_replay_call(p_lobby uuid, p_host uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._play_secret_ok(p_lobby, p_host) then raise exception 'not the host'; end if;
  update public.mich_play_lobbies set call_replays = call_replays + 1
   where id = p_lobby and phase in ('question', 'reveal') and question->>'game_type' = 'hear_the_call';
end $$;

-- ── Host (a player on a phone) ──────────────────────────────────────────────────────────────────────
-- "I'm the host". Free if nobody holds it or the holder's phone has been gone a minute.
create or replace function public.play_claim_host(p_player uuid, p_seat uuid) returns void
language plpgsql security definer set search_path = public as $$
declare pl public.mich_play_players; l public.mich_play_lobbies; h public.mich_play_players;
begin
  if not public._play_secret_ok(p_player, p_seat) then raise exception 'not your seat'; end if;
  select * into pl from public.mich_play_players where id = p_player;
  select * into l from public.mich_play_lobbies where id = pl.lobby_id for update;
  select * into h from public.mich_play_players where id = l.host_player_id;
  if h.id is not null and h.id <> p_player and h.last_seen > now() - interval '60 seconds' then
    raise exception '% is already the host', h.nickname;
  end if;
  update public.mich_play_lobbies set host_player_id = p_player where id = l.id;
end $$;

-- Everything the host can do, from their phone. Checks the seat is the host, then runs the lobby-key function
-- with the lobby's own key (which never leaves the server).
create or replace function public.play_host(p_player uuid, p_seat uuid, p_action text, p_args jsonb default '{}')
returns void language plpgsql security definer set search_path = public as $$
declare pl public.mich_play_players; l public.mich_play_lobbies; k uuid;
begin
  if not public._play_secret_ok(p_player, p_seat) then raise exception 'not your seat'; end if;
  select * into pl from public.mich_play_players where id = p_player;
  select * into l from public.mich_play_lobbies where id = pl.lobby_id;
  if l.host_player_id is distinct from p_player then raise exception 'only the host can do that'; end if;
  select secret into k from public.mich_play_secrets where id = l.id;
  case p_action
    when 'set_range' then perform public.play_set_range(l.id, k, (p_args->>'from')::int, (p_args->>'to')::int);
    when 'start'     then perform public.play_start(l.id, k);
    when 'preview'   then perform public.play_preview(l.id, p_args->>'game', k);
    when 'pick'      then perform public.play_pick(l.id, p_args->>'game', k);
    when 'advance'   then perform public.play_advance(l.id, k);
    when 'rematch'   then perform public.play_rematch(l.id, k);
    when 'end'       then perform public.play_end(l.id, k);
    when 'replay_call' then perform public.play_replay_call(l.id, k);
    when 'pause' then
      update public.mich_play_lobbies set paused_at = now() where id = l.id and paused_at is null;
    when 'resume' then
      -- push every clock forward by the pause, so the timer, clue schedule and reveal countdown pick up where they were
      update public.mich_play_lobbies
         set phase_ends_at = phase_ends_at + (now() - paused_at),
             phase_started_at = phase_started_at + (now() - paused_at), paused_at = null
       where id = l.id and paused_at is not null;
    else raise exception 'unknown host action %', p_action;
  end case;
end $$;

-- ── Answering ──────────────────────────────────────────────────────────────────────────────────────
create or replace function public.play_submit(p_player uuid, p_seat uuid, p_answer jsonb, p_final boolean default true)
returns jsonb language plpgsql security definer set search_path = public as $$
declare pl public.mich_play_players; l public.mich_play_lobbies; k public.mich_play_keys; a public.mich_play_answers;
        v_spots jsonb; v_left numeric; v_pts int := 0; v_ok boolean := false; v_pid int; v_diff int; v_list boolean;
begin
  if not public._play_secret_ok(p_player, p_seat) then raise exception 'not your seat'; end if;
  select * into pl from public.mich_play_players where id = p_player;
  select * into l from public.mich_play_lobbies where id = pl.lobby_id;
  if l.paused_at is not null then raise exception 'Game is paused'; end if;
  if l.phase <> 'question' or now() > l.phase_ends_at + interval '1.5 seconds' then
    raise exception 'Time is up';
  end if;
  select * into k from public.mich_play_keys where lobby_id = l.id and round = l.round and q_index = l.q_index;
  insert into public.mich_play_answers (lobby_id, round, q_index, player_id)
  values (l.id, l.round, l.q_index, p_player) on conflict do nothing;
  select * into a from public.mich_play_answers
   where lobby_id = l.id and round = l.round and q_index = l.q_index and player_id = p_player for update;
  if a.is_final then raise exception 'Already locked in'; end if;
  update public.mich_play_players set last_seen = now() where id = p_player;

  v_list := k.game_type in ('name_them_all', 'best_at_number', 'top5', 'guess_season');
  -- Give up: done with this question, no points. Everyone giving up ends the timer early (below).
  if p_answer ? 'give_up' then
    update public.mich_play_answers set is_final = true, gave_up = true, updated_at = now()
     where lobby_id = l.id and round = l.round and q_index = l.q_index and player_id = p_player;
    p_answer := null; v_list := true;   -- skip scoring; list-branch return shape
  end if;
  v_left := greatest(0, extract(epoch from (l.phase_ends_at - now())) / k.time_limit);

  if p_answer is null then
    null;
  elsif v_list then
    if p_answer ? 'player_id' then
      v_pid := (p_answer->>'player_id')::int;
      if a.picks @> jsonb_build_array(jsonb_build_object('player_id', v_pid)) then
        return jsonb_build_object('duplicate', true);
      end if;
      v_ok := exists (select 1 from public._play_right_ids(k.game_type, k.payload) r where r.player_id = v_pid);
      if k.game_type = 'guess_season' and v_ok then
        select jsonb_agg(i - 1) into v_spots from jsonb_array_elements(k.payload->'spots') with ordinality t(sp, i)
         where (sp->>'player_id')::int = v_pid;
      end if;
      update public.mich_play_answers
         set picks = picks || jsonb_build_array(jsonb_build_object('player_id', v_pid, 'correct', v_ok)
                                                || jsonb_strip_nulls(jsonb_build_object('spots', v_spots))),
             correct = correct + v_ok::int, is_final = p_final, updated_at = now()
       where lobby_id = l.id and round = l.round and q_index = l.q_index and player_id = p_player;
    else
      update public.mich_play_answers set is_final = p_final, updated_at = now()
       where lobby_id = l.id and round = l.round and q_index = l.q_index and player_id = p_player;
    end if;
  else
    -- single answer: scored now, from the server clock. Points shown only at the reveal.
    if k.game_type in ('season_trivia', 'hear_the_call') then
      v_ok := p_answer->>'choice' = k.payload->>'answer';
      v_pts := case when v_ok then round(500 + 500 * v_left) else 0 end;
    elsif k.game_type in ('guess_player', 'guess_stat_line', 'photo_puzzle') then
      v_ok := (p_answer->>'player_id')::int = (k.payload->>'answer_player_id')::int;
      v_pts := case when v_ok then round(400 + 600 * v_left) else 0 end;
    else  -- guess_season, the_game: a year. Exact 1000, off by one 600, by two 300, scaled by speed
      v_diff := abs((p_answer->>'season')::int - (k.payload->>'answer_season')::int);
      v_ok := v_diff = 0;
      v_pts := round((case v_diff when 0 then 1000 when 1 then 600 when 2 then 300 else 0 end) * (0.6 + 0.4 * v_left));
    end if;
    v_pts := greatest(0, v_pts - 200 * a.hints);
    update public.mich_play_answers
       set picks = jsonb_build_array(p_answer), is_final = true, points = v_pts, correct = v_ok::int, updated_at = now()
     where lobby_id = l.id and round = l.round and q_index = l.q_index and player_id = p_player;
  end if;

  -- everyone still connected has locked in: end the timer now instead of waiting it out
  if not exists (select 1 from public.mich_play_players p
                  where p.lobby_id = l.id and p.last_seen > now() - interval '20 seconds'
                    and not exists (select 1 from public.mich_play_answers x
                                     where x.lobby_id = l.id and x.round = l.round and x.q_index = l.q_index
                                       and x.player_id = p.id and x.is_final)) then
    update public.mich_play_lobbies set phase_ends_at = least(phase_ends_at, now()) where id = l.id;
  end if;
  return case when v_list then jsonb_strip_nulls(jsonb_build_object('correct', v_ok, 'spots', v_spots))
              else jsonb_build_object('locked', true) end;
end $$;

-- One hint, private to the phone that asked, -200 points on this question.
create or replace function public.play_hint(p_player uuid, p_seat uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare pl public.mich_play_players; l public.mich_play_lobbies; k public.mich_play_keys; a public.mich_play_answers;
        v_hints jsonb; v_shown int; v_elapsed numeric; v_h jsonb; r record; v_pid int;
begin
  if not public._play_secret_ok(p_player, p_seat) then raise exception 'not your seat'; end if;
  select * into pl from public.mich_play_players where id = p_player;
  select * into l from public.mich_play_lobbies where id = pl.lobby_id;
  if l.paused_at is not null then raise exception 'Game is paused'; end if;
  if l.phase <> 'question' or now() > l.phase_ends_at then raise exception 'Time is up'; end if;
  select * into k from public.mich_play_keys where lobby_id = l.id and round = l.round and q_index = l.q_index;
  insert into public.mich_play_answers (lobby_id, round, q_index, player_id)
  values (l.id, l.round, l.q_index, p_player) on conflict do nothing;
  select * into a from public.mich_play_answers
   where lobby_id = l.id and round = l.round and q_index = l.q_index and player_id = p_player;
  if a.is_final and k.game_type not in ('name_them_all', 'best_at_number', 'top5') then
    raise exception 'Already locked in';
  end if;
  v_elapsed := extract(epoch from (now() - l.phase_started_at));

  if k.game_type in ('season_trivia', 'hear_the_call') then
    if a.hints >= 1 then raise exception 'Only one hint on this one'; end if;
    v_h := jsonb_build_object('label', '50/50', 'remove',
             (select jsonb_agg(c) from (select c from jsonb_array_elements_text(k.payload->'choices') c
                                         where c <> k.payload->>'answer' order by random() limit 2) x));
  elsif k.game_type in ('guess_player', 'the_game') then
    -- the next clue the TV hasn't shown yet (TV reveals one every 12 s / 15 s)
    v_hints := case when k.game_type = 'guess_player' then l.question->'clues' else l.question->'hints' end;
    v_shown := case when k.game_type = 'guess_player' then 1 + floor(v_elapsed / 12) else floor(v_elapsed / 15) end;
    v_h := v_hints -> (v_shown + a.hints)::int;
    -- out of clues: one last hint, his first name
    if v_h is null and k.game_type = 'guess_player' and not (a.hinted @> array[(k.payload->>'answer_player_id')::int]) then
      v_h := jsonb_build_object('label', 'First name', 'value', split_part(k.payload->>'answer', ' ', 1));
      v_pid := (k.payload->>'answer_player_id')::int;
    end if;
  elsif k.game_type = 'photo_puzzle' then
    v_hints := jsonb_build_array(jsonb_build_object('label', 'Position · years', 'value',
                                   (k.payload->>'position') || ' · ' || (k.payload->>'years')),
                                 jsonb_build_object('label', 'First name', 'value', split_part(k.payload->>'answer', ' ', 1)));
    v_h := v_hints -> a.hints;
  elsif k.game_type = 'guess_stat_line' then
    v_hints := jsonb_build_array(jsonb_build_object('label', 'Jersey', 'value', '#' || (k.payload->>'hint_jersey')),
                                 jsonb_build_object('label', 'First name', 'value', split_part(k.payload->>'answer', ' ', 1)));
    v_h := v_hints -> a.hints;
  elsif k.game_type = 'guess_season' then
    -- a DRAFTED starter this phone hasn't named or been hinted yet (owner call 2026-12-14): his circle lights up,
    -- with his first name (-100)
    select jsonb_build_object('label', initcap(sp->>'side') || ' · ' || (sp->>'role'),
                              'value', format('First name: %s', split_part(sp->>'player', ' ', 1)), 'spot', i - 1),
           (sp->>'player_id')::int
      into v_h, v_pid
      from jsonb_array_elements(k.payload->'spots') with ordinality t(sp, i)
     where sp->>'player_id' is not null and coalesce((sp->>'drafted')::boolean, false)   -- hints are drafted starters only
       and not a.picks @> jsonb_build_array(jsonb_build_object('player_id', (sp->>'player_id')::int))
       and not a.hinted @> array[(sp->>'player_id')::int]
     order by random() limit 1;
  else
    -- list games: the best-ranked answer this player hasn't found AND hasn't been hinted, so each press is a new
    -- player (it used to repeat No. 1 until you found him)
    select rr.player_id, q.player, q.position, q.first_year, q.last_year, rr.rank into r
      from public._play_right_ids(k.game_type, k.payload) rr
      join public.mich_q_players q on q.player_id = rr.player_id
     where not a.picks @> jsonb_build_array(jsonb_build_object('player_id', rr.player_id))
       and not a.hinted @> array[rr.player_id]
     order by rr.rank, random() limit 1;
    if r.player is not null then
      v_pid := r.player_id;
      v_h := jsonb_build_object('label', case when k.game_type = 'name_them_all' then 'Someone you missed'
                                              else 'No. ' || r.rank end,
                                'value', format('First name: %s · %s · %s–%s', split_part(r.player, ' ', 1), r.position,
                                                r.first_year, r.last_year));
    end if;
  end if;
  if v_h is null then raise exception 'No more hints'; end if;
  update public.mich_play_answers set hints = hints + 1,
         hinted = case when v_pid is null then hinted else array_append(hinted, v_pid) end
   where lobby_id = l.id and round = l.round and q_index = l.q_index and player_id = p_player;
  return v_h || jsonb_build_object('hints_used', a.hints + 1);
end $$;

-- ── Host: close a question, score it, build the reveal ────────────────────────────────────────────
create or replace function public.play_close(p_lobby uuid, p_host uuid) returns void
language plpgsql security definer set search_path = public as $$
declare l public.mich_play_lobbies; k public.mich_play_keys; v_reveal jsonb; v_answer jsonb;
        slot int[] := array[400, 300, 250, 200, 150];
begin
  if not public._play_secret_ok(p_lobby, p_host) then raise exception 'not the host'; end if;
  select * into l from public.mich_play_lobbies where id = p_lobby for update;
  if l.phase <> 'question' or l.paused_at is not null then return; end if;
  if now() < l.phase_ends_at - interval '0.3 seconds' then raise exception 'question still open'; end if;
  select * into k from public.mich_play_keys where lobby_id = l.id and round = l.round and q_index = l.q_index;

  -- list games score at close: unique finds earn a bonus, so every pick has to be in first
  if k.game_type = 'name_them_all' then
    update public.mich_play_answers a set points = greatest(0, coalesce((
        select sum(100 + case when not exists (
                 select 1 from public.mich_play_answers o
                  where o.lobby_id = a.lobby_id and o.round = a.round and o.q_index = a.q_index
                    and o.player_id <> a.player_id
                    and o.picks @> jsonb_build_array(jsonb_build_object('player_id', (pk->>'player_id')::int, 'correct', true)))
               then 100 else 0 end)
          from jsonb_array_elements(a.picks) pk where (pk->>'correct')::boolean), 0) - 200 * a.hints)
     where a.lobby_id = l.id and a.round = l.round and a.q_index = l.q_index;
  elsif k.game_type = 'guess_season' then
    update public.mich_play_answers a set points = greatest(0, 100 * a.correct - 100 * a.hints)
     where a.lobby_id = l.id and a.round = l.round and a.q_index = l.q_index;
  elsif k.game_type in ('best_at_number', 'top5') then
    update public.mich_play_answers a set points = greatest(0, coalesce((
        select sum(slot[rr.rank]) from public._play_right_ids(k.game_type, k.payload) rr
         where a.picks @> jsonb_build_array(jsonb_build_object('player_id', rr.player_id))), 0) - 200 * a.hints)
     where a.lobby_id = l.id and a.round = l.round and a.q_index = l.q_index;
  end if;
  update public.mich_play_players p set score = coalesce((select sum(points) from public.mich_play_answers a
                                                          where a.player_id = p.id), 0)
   where p.lobby_id = l.id;

  v_answer := case
    when k.game_type = 'season_trivia' then jsonb_build_object('text', k.payload->>'answer', 'detail', k.payload->>'detail')
    when k.game_type = 'hear_the_call' then jsonb_build_object('text', k.payload->>'answer', 'detail', k.payload->>'detail',
      'call_id', k.payload->>'call_id')
    when k.game_type = 'photo_puzzle' then jsonb_build_object('text', k.payload->>'answer',
      'player_id', k.payload->'answer_player_id', 'photo_id', k.payload->>'photo_id',
      'detail', (k.payload->>'position') || ' · ' || (k.payload->>'years'))
    when k.game_type in ('guess_player', 'guess_stat_line') then jsonb_build_object(
      'text', k.payload->>'answer', 'player_id', k.payload->'answer_player_id',
      'detail', case when k.game_type = 'guess_stat_line' then (k.payload->>'answer_season') || ' season' end)
    when k.game_type = 'guess_season' then jsonb_build_object('text', (k.payload->>'answer_season') || ' starters',
      'spots', (select jsonb_agg(sp || jsonb_build_object('i', i - 1, 'found_by',
                  (select coalesce(jsonb_agg(pp.nickname), '[]') from public.mich_play_answers o
                     join public.mich_play_players pp on pp.id = o.player_id
                    where o.lobby_id = l.id and o.round = l.round and o.q_index = l.q_index
                      and o.picks @> jsonb_build_array(jsonb_build_object('player_id', (sp->>'player_id')::int, 'correct', true))))
                  order by i)
                  from jsonb_array_elements(k.payload->'spots') with ordinality t(sp, i)))
    when k.game_type = 'the_game' then jsonb_build_object('text', k.payload->>'answer_season',
      'detail', (k.payload->'hints'->2->>'value'))
    else jsonb_build_object('list', (select jsonb_agg(jsonb_build_object('rank', rr.rank, 'player_id', rr.player_id,
            'player', q.player, 'position', q.position, 'years', q.first_year || '–' || q.last_year,
            'found_by', (select coalesce(jsonb_agg(pp.nickname), '[]') from public.mich_play_answers o
                           join public.mich_play_players pp on pp.id = o.player_id
                          where o.lobby_id = l.id and o.round = l.round and o.q_index = l.q_index
                            and o.picks @> jsonb_build_array(jsonb_build_object('player_id', rr.player_id))))
            order by rr.rank, q.score desc)
          from public._play_right_ids(k.game_type, k.payload) rr join public.mich_q_players q on q.player_id = rr.player_id))
  end;
  select jsonb_agg(jsonb_build_object('player_id', p.id, 'nickname', p.nickname, 'color', p.color,
           'points', coalesce(a.points, 0), 'correct', coalesce(a.correct, 0), 'hints', coalesce(a.hints, 0),
           'answered', a.player_id is not null and jsonb_array_length(a.picks) > 0,
           'gave_up', coalesce(a.gave_up, false),
           'answer', case when a.picks is null or jsonb_array_length(a.picks) = 0 then null
                          when k.game_type in ('season_trivia', 'hear_the_call') then a.picks->0->>'choice'
                          when k.game_type = 'the_game' then a.picks->0->>'season'
                          when k.game_type in ('guess_player', 'guess_stat_line', 'photo_puzzle') then
                               (select q.player from public.mich_q_players q where q.player_id = (a.picks->0->>'player_id')::int)
                          else a.correct || ' found' end,
           'score', p.score) order by coalesce(a.points, 0) desc, p.score desc)
    into v_reveal
    from public.mich_play_players p
    left join public.mich_play_answers a on a.player_id = p.id and a.lobby_id = l.id and a.round = l.round
                                        and a.q_index = l.q_index
   where p.lobby_id = l.id;
  update public.mich_play_lobbies
     set phase = 'reveal', reveal = jsonb_build_object('game_type', k.game_type, 'answer', v_answer, 'results', v_reveal),
         phase_started_at = now(), phase_ends_at = null
   where id = l.id;
end $$;

-- Host: move on. video -> question; reveal -> next question, or the next round (video, or a pick every 2 rounds),
-- or the end after round 10.
create or replace function public.play_advance(p_lobby uuid, p_host uuid) returns void
language plpgsql security definer set search_path = public as $$
declare l public.mich_play_lobbies; v_last uuid;
begin
  if not public._play_secret_ok(p_lobby, p_host) then raise exception 'not the host'; end if;
  select * into l from public.mich_play_lobbies where id = p_lobby for update;
  if l.paused_at is not null then raise exception 'Game is paused'; end if;
  if l.phase = 'video' and l.round % 2 = 1 then
    -- first round of a new game type: how-to-play screen; the host taps Ready (owner call 2026-12-14)
    update public.mich_play_lobbies set phase = 'rules', phase_started_at = now(), phase_ends_at = null where id = p_lobby;
  elsif l.phase in ('video', 'rules') or (l.phase = 'reveal' and l.q_index < 3) then
    perform public._play_open(p_lobby);
  elsif l.phase = 'reveal' and l.round >= 10 then
    update public.mich_play_lobbies set phase = 'finished', phase_started_at = now(), phase_ends_at = null where id = p_lobby;
  elsif l.phase = 'reveal' then
    if l.round % 2 = 0 then
      -- a new game type every 2 rounds; last place picks (ties: whoever joined last)
      select id into v_last from public.mich_play_players where lobby_id = p_lobby
       order by score, (last_seen > now() - interval '20 seconds') desc, joined_at desc limit 1;
      update public.mich_play_lobbies
         set phase = 'pick', round = l.round + 1, q_index = 0, picker_id = v_last, pick_preview = null,
             phase_started_at = now(), phase_ends_at = now() + interval '45 seconds'
       where id = p_lobby;
    else
      update public.mich_play_lobbies
         set phase = 'video', round = l.round + 1, q_index = 0, video = l.round % 3,
             phase_started_at = now(), phase_ends_at = now() + interval '12 seconds'
       where id = p_lobby;
    end if;
  end if;
end $$;

-- Host: start over with the same players (scores back to 0).
-- "End game": straight to the final standings, from any phase (TV or the host phone through play_host)
create or replace function public.play_end(p_lobby uuid, p_host uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._play_secret_ok(p_lobby, p_host) then raise exception 'not the host'; end if;
  update public.mich_play_lobbies set phase = 'finished', paused_at = null, phase_started_at = now(), phase_ends_at = null
   where id = p_lobby and phase <> 'finished';
end $$;

create or replace function public.play_rematch(p_lobby uuid, p_host uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._play_secret_ok(p_lobby, p_host) then raise exception 'not the host'; end if;
  delete from public.mich_play_answers where lobby_id = p_lobby;
  delete from public.mich_play_keys where lobby_id = p_lobby;
  update public.mich_play_players set score = 0 where lobby_id = p_lobby;
  update public.mich_play_lobbies set phase = 'lobby', paused_at = null, round = 0, q_index = 0, game_type = null, picker_id = null,
         question = null, reveal = null, phase_started_at = now(), phase_ends_at = null where id = p_lobby;
end $$;

do $$ declare f text; begin
  foreach f in array array['play_now()', 'play_create(text,int,int)', 'play_set_range(uuid,uuid,int,int)',
    'play_join(text,text)', 'play_heartbeat(uuid,uuid)', 'play_start(uuid,uuid)',
    'play_pick(uuid,text,uuid,uuid,uuid)', 'play_preview(uuid,text,uuid,uuid,uuid)', 'play_submit(uuid,uuid,jsonb,boolean)', 'play_hint(uuid,uuid)',
    'play_close(uuid,uuid)', 'play_advance(uuid,uuid)', 'play_rematch(uuid,uuid)',
    'play_claim_host(uuid,uuid)', 'play_host(uuid,uuid,text,jsonb)', 'play_set_calls(uuid,uuid,boolean)', 'play_replay_call(uuid,uuid)', 'play_end(uuid,uuid)'] loop
    execute format('grant execute on function public.%s to anon, authenticated', f);
  end loop;
  -- internals are not callable from clients
  foreach f in array array['_play_open(uuid)', '_play_public(text,jsonb)', '_play_secret_ok(uuid,uuid)'] loop
    execute format('revoke execute on function public.%s from public, anon, authenticated', f);
  end loop;
end $$;
