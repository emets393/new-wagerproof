-- Edge Stories: the owner's wording for the big-play intro.
-- The words that slam in before the hold ("Big Play", "Huge Edge", "Major
-- Insight"...). Short on purpose: it is set in very large type.
-- See .claude/docs/36_edge_stories.md.

ALTER TABLE public.stories
  ADD COLUMN IF NOT EXISTS intro_title text NOT NULL DEFAULT 'Big Play'
    CHECK (char_length(btrim(intro_title)) BETWEEN 1 AND 24);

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
