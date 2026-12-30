-- Edge Stories: a story the owner writes himself, with no trigger behind it.
--
-- His words go in exactly as typed: no model call, so this works whether or
-- not the story-writer function is deployed. The story lands 'ready', with a
-- notification drafted from his headline that he can rewrite on the send
-- screen. A pick is optional: leave it out and the story is information only.
-- See .claude/docs/36_edge_stories.md.

CREATE OR REPLACE FUNCTION public.create_manual_story(
  p_title text,
  p_body text,
  p_pick_title text DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_title text := btrim(COALESCE(p_title, ''));
  v_body text := btrim(COALESCE(p_body, ''));
  v_pick text := NULLIF(btrim(COALESCE(p_pick_title, '')), '');
  v_paragraphs jsonb;
  v_first text;
  v_id uuid;
BEGIN
  PERFORM public._push_broadcast_require_admin();
  IF v_title = '' THEN RAISE EXCEPTION 'a story needs a headline' USING ERRCODE = '22023'; END IF;
  IF v_body = '' THEN RAISE EXCEPTION 'a story needs some text' USING ERRCODE = '22023'; END IF;

  -- A blank line starts a new paragraph.
  SELECT COALESCE(jsonb_agg(btrim(p) ORDER BY n), '[]'::jsonb), (array_agg(btrim(p) ORDER BY n))[1]
  INTO v_paragraphs, v_first
  FROM regexp_split_to_table(v_body, E'\\n\\s*\\n') WITH ORDINALITY AS t(p, n)
  WHERE btrim(p) <> '';

  INSERT INTO public.stories (situation, source, status, title, push_title, push_body, teaser,
                              picks, facts, blocks, owner_brief, created_by)
  VALUES (
    'custom', 'manual', 'ready', v_title,
    left(v_title, 65),
    left(v_first, 240),
    -- With a pick, the opening paragraph may name it, and the teaser is what
    -- a locked reader sees. So it stays neutral unless there is no pick.
    CASE WHEN v_pick IS NULL THEN left(v_first, 280) ELSE 'The full breakdown and the pick are inside.' END,
    CASE WHEN v_pick IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(jsonb_build_object('title', v_pick)) END,
    jsonb_build_object('situation', 'custom', 'owner_text', v_body, 'subjects', '[]'::jsonb),
    jsonb_build_array(jsonb_build_object('type', 'read', 'paragraphs', v_paragraphs)),
    v_body, auth.uid()
  ) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_manual_story(text, text, text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.create_manual_story(text, text, text) TO authenticated;
