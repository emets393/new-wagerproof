-- Edge Stories: who gets a story, and who gets its pick.
-- See .claude/docs/36_edge_stories.md ("Audience and pick access").
--
-- A story page is also a public web page (for search traffic), so "published"
-- can no longer mean "every signed-in user may read the whole row": the pick
-- would leak to non-subscribers straight off the table. Reads now go through
-- get_story(), which decides per caller what comes back.

ALTER TABLE public.stories
  -- The bets this story is about, snapshotted from the trigger's subjects
  -- (facts.pick). Empty for an information-only story, which is a normal case:
  -- the owner writes articles with no bet in them.
  ADD COLUMN IF NOT EXISTS picks jsonb NOT NULL DEFAULT '[]'::jsonb,
  -- Owner switch: false publishes the story as information only, whatever the
  -- trigger carried.
  ADD COLUMN IF NOT EXISTS include_picks boolean NOT NULL DEFAULT true,
  -- 'pro' hides the pick from non-subscribers; 'everyone' gives it away.
  ADD COLUMN IF NOT EXISTS pick_access text NOT NULL DEFAULT 'pro'
    CHECK (pick_access IN ('everyone', 'pro')),
  -- What a non-subscriber sees in place of the write-up when the pick is
  -- locked. Written by the story writer to sell the story without naming the bet.
  ADD COLUMN IF NOT EXISTS teaser text,
  -- Who receives the notification. Same vocabulary as push_broadcasts.
  ADD COLUMN IF NOT EXISTS target_subscription text NOT NULL DEFAULT 'all'
    CHECK (target_subscription IN ('all', 'pro', 'free')),
  ADD COLUMN IF NOT EXISTS target_platforms text[] NOT NULL DEFAULT ARRAY['ios', 'android']::text[]
    CHECK (target_platforms <@ ARRAY['ios', 'android']::text[] AND cardinality(target_platforms) >= 1);

-- The table itself is now admin-only. Everyone else reads through get_story().
DROP POLICY IF EXISTS "Signed-in users read published stories" ON public.stories;

-- One published story, shaped for the caller. Callable signed out, because the
-- web page is public. When the pick is locked for this caller the row carries
-- the headline and teaser only: no picks, no fact sheet, no write-up (the
-- write-up names the bet). `picks_locked` tells the page to show the upsell.
CREATE OR REPLACE FUNCTION public.get_story(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  s public.stories%ROWTYPE;
  has_picks boolean;
  can_see boolean;
BEGIN
  SELECT * INTO s FROM public.stories WHERE id = p_id AND status = 'published';
  IF NOT FOUND THEN RETURN NULL; END IF;

  has_picks := s.include_picks AND jsonb_array_length(s.picks) > 0;
  can_see := NOT has_picks
    OR s.pick_access = 'everyone'
    OR (auth.uid() IS NOT NULL AND (
          public.has_role(auth.uid(), 'admin')
          OR EXISTS (SELECT 1 FROM public.profiles p
                     WHERE p.user_id = auth.uid() AND COALESCE(p.subscription_active, false))));

  RETURN jsonb_build_object(
    'id', s.id, 'situation', s.situation, 'title', s.title, 'published_at', s.published_at,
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
