-- Edge Stories: the owner's per-story switch for the big-play intro.
-- Most notifications open the story directly; a story marked here plays the
-- hold-to-open animation first. See .claude/docs/36_edge_stories.md.

ALTER TABLE public.stories
  ADD COLUMN IF NOT EXISTS dramatic_intro boolean NOT NULL DEFAULT false;

-- get_story() gains `dramatic_intro`, so the app knows before it draws anything.
-- Returned even when the pick is locked: the intro then shows the headline only.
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
    'dramatic_intro', s.dramatic_intro,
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
