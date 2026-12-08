-- Keep reel engagement counters consistent with the normalized child tables.
CREATE OR REPLACE FUNCTION private.sync_videogram_reel_like_count()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE target_id text;
BEGIN
  target_id := CASE WHEN TG_OP = 'DELETE' THEN OLD.reel_id ELSE NEW.reel_id END;
  UPDATE public.reels
     SET like_count = (SELECT count(*) FROM public.reel_likes WHERE reel_id = target_id)
   WHERE id = target_id;
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$function$;

CREATE OR REPLACE FUNCTION private.sync_videogram_reel_comment_count()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE target_id text;
BEGIN
  target_id := CASE WHEN TG_OP = 'DELETE' THEN OLD.reel_id ELSE NEW.reel_id END;
  UPDATE public.reels
     SET comment_count = (
       SELECT count(*) FROM public.reel_comments
        WHERE reel_id = target_id AND status = 'active'
     )
   WHERE id = target_id;
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$function$;

DROP TRIGGER IF EXISTS reel_likes_sync_count ON public.reel_likes;
CREATE TRIGGER reel_likes_sync_count
AFTER INSERT OR DELETE ON public.reel_likes
FOR EACH ROW EXECUTE FUNCTION private.sync_videogram_reel_like_count();

DROP TRIGGER IF EXISTS reel_comments_sync_count ON public.reel_comments;
CREATE TRIGGER reel_comments_sync_count
AFTER INSERT OR DELETE OR UPDATE OF status ON public.reel_comments
FOR EACH ROW EXECUTE FUNCTION private.sync_videogram_reel_comment_count();

UPDATE public.reels r
   SET like_count = (SELECT count(*) FROM public.reel_likes l WHERE l.reel_id = r.id),
       comment_count = (SELECT count(*) FROM public.reel_comments c WHERE c.reel_id = r.id AND c.status = 'active');
