-- Edge Stories: the send step.
--
-- Publishing a story and notifying people reuse the admin push-broadcast
-- machinery (leased, resumable, with its own kill switch) instead of a second
-- sender: a story's notification IS a push_broadcasts row with
-- deep_link_route = 'story' and the story's id in extra_data. App builds that
-- predate stories read an unknown route as 'feed', so they open the home feed.
-- See .claude/docs/36_edge_stories.md.

ALTER TABLE public.push_broadcasts DROP CONSTRAINT IF EXISTS push_broadcasts_deep_link_route_check;
ALTER TABLE public.push_broadcasts ADD CONSTRAINT push_broadcasts_deep_link_route_check
  CHECK (deep_link_route IN ('feed', 'agents', 'outliers', 'story'));

-- The story's notification as a DRAFT broadcast: nothing is sent. Lets the
-- owner test-send to his own phone and see the audience size before sending.
CREATE OR REPLACE FUNCTION public.prepare_story_broadcast(p_story_id uuid)
RETURNS public.push_broadcasts
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  s public.stories%ROWTYPE;
  b public.push_broadcasts;
BEGIN
  PERFORM public._push_broadcast_require_admin();
  SELECT * INTO s FROM public.stories WHERE id = p_story_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'story not found' USING ERRCODE = 'P0002'; END IF;
  IF s.status <> 'ready' THEN
    RAISE EXCEPTION 'story is %, not ready to send', s.status USING ERRCODE = '55000';
  END IF;
  IF COALESCE(btrim(s.push_title), '') = '' OR COALESCE(btrim(s.push_body), '') = '' THEN
    RAISE EXCEPTION 'story has no notification text' USING ERRCODE = '22023';
  END IF;

  IF s.broadcast_id IS NOT NULL THEN
    UPDATE public.push_broadcasts
    SET title = s.push_title, body = s.push_body, deep_link_route = 'story',
        extra_data = jsonb_build_object('story_id', s.id::text),
        target_platforms = s.target_platforms, target_subscription = s.target_subscription
    WHERE id = s.broadcast_id AND status = 'draft'
    RETURNING * INTO b;
  END IF;
  IF b.id IS NULL THEN
    INSERT INTO public.push_broadcasts (title, body, deep_link_route, extra_data, target_platforms, target_subscription, created_by)
    VALUES (s.push_title, s.push_body, 'story', jsonb_build_object('story_id', s.id::text),
            s.target_platforms, s.target_subscription, auth.uid())
    RETURNING * INTO b;
    UPDATE public.stories SET broadcast_id = b.id WHERE id = s.id;
  END IF;
  RETURN b;
END;
$$;

-- Publish a story, and by default notify its audience. One transaction: a
-- story is never published with its notification half-queued, or the reverse.
-- p_notify = false publishes the page without sending anything.
CREATE OR REPLACE FUNCTION public.publish_story(p_story_id uuid, p_notify boolean DEFAULT true)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  b public.push_broadcasts;
  s public.stories%ROWTYPE;
BEGIN
  PERFORM public._push_broadcast_require_admin();
  -- Raises unless the story is 'ready', so a second tap cannot send twice.
  b := public.prepare_story_broadcast(p_story_id);

  UPDATE public.stories SET status = 'published', published_at = now()
  WHERE id = p_story_id RETURNING * INTO s;
  UPDATE public.story_candidates SET status = 'sent' WHERE id = s.candidate_id;

  IF p_notify THEN
    b := public.send_push_broadcast_now(b.id);
  END IF;

  RETURN jsonb_build_object('story_id', s.id, 'published_at', s.published_at, 'notified', p_notify,
                            'broadcast_id', b.id, 'recipients', b.recipients_total);
END;
$$;

REVOKE ALL ON FUNCTION public.prepare_story_broadcast(uuid) FROM public, anon;
REVOKE ALL ON FUNCTION public.publish_story(uuid, boolean) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.prepare_story_broadcast(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.publish_story(uuid, boolean) TO authenticated;

-- get_story: the owner can open a story before it is published (to preview
-- it, and so a test notification has something to open).
CREATE OR REPLACE FUNCTION public.get_story(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  s public.stories%ROWTYPE;
  is_admin boolean := auth.uid() IS NOT NULL AND public.has_role(auth.uid(), 'admin');
  has_picks boolean;
  can_see boolean;
BEGIN
  SELECT * INTO s FROM public.stories
  WHERE id = p_id AND (status = 'published' OR (is_admin AND status = 'ready'));
  IF NOT FOUND THEN RETURN NULL; END IF;

  has_picks := s.include_picks AND jsonb_array_length(s.picks) > 0;
  can_see := NOT has_picks
    OR s.pick_access = 'everyone'
    OR is_admin
    OR (auth.uid() IS NOT NULL AND EXISTS (
          SELECT 1 FROM public.profiles p
          WHERE p.user_id = auth.uid() AND COALESCE(p.subscription_active, false)));

  RETURN jsonb_build_object(
    'id', s.id, 'situation', s.situation, 'title', s.title,
    'published_at', s.published_at,
    'dramatic_intro', s.dramatic_intro,
    'intro_title', s.intro_title,
    'has_picks', has_picks,
    'picks_locked', NOT can_see,
    'pick_count', CASE WHEN has_picks THEN jsonb_array_length(s.picks) ELSE 0 END,
    'teaser', s.teaser,
    'picks', CASE WHEN can_see AND has_picks THEN s.picks ELSE '[]'::jsonb END,
    'blocks', CASE WHEN can_see THEN s.blocks ELSE '[]'::jsonb END,
    'facts', CASE WHEN can_see THEN s.facts ELSE NULL END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_story(uuid) FROM public;
GRANT EXECUTE ON FUNCTION public.get_story(uuid) TO anon, authenticated, service_role;

-- The public list of stories, newest first. Titles and teasers only: nothing
-- here says which side a locked pick is on.
CREATE OR REPLACE FUNCTION public.list_stories(p_limit int DEFAULT 30)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.published_at DESC), '[]'::jsonb)
  FROM (
    SELECT s.id, s.situation, s.title, s.teaser, s.published_at, s.dramatic_intro,
           (s.include_picks AND jsonb_array_length(s.picks) > 0) AS has_picks
    FROM public.stories s
    WHERE s.status = 'published'
    ORDER BY s.published_at DESC
    LIMIT LEAST(GREATEST(COALESCE(p_limit, 30), 1), 100)
  ) x;
$$;

REVOKE ALL ON FUNCTION public.list_stories(int) FROM public;
GRANT EXECUTE ON FUNCTION public.list_stories(int) TO anon, authenticated, service_role;
