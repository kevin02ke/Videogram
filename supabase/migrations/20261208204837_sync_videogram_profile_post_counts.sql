CREATE OR REPLACE FUNCTION private.sync_videogram_post_count()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  old_author uuid;
  new_author uuid;
BEGIN
  IF TG_OP = 'DELETE' THEN
    old_author := OLD.author_id;
    UPDATE public.profiles
       SET posts_count = (
         SELECT count(*) FROM public.posts
          WHERE author_id = old_author AND status = 'active'
       )
     WHERE id = old_author;
    RETURN OLD;
  END IF;

  new_author := NEW.author_id;
  IF TG_OP = 'UPDATE' AND OLD.author_id IS DISTINCT FROM NEW.author_id THEN
    old_author := OLD.author_id;
    UPDATE public.profiles
       SET posts_count = (
         SELECT count(*) FROM public.posts
          WHERE author_id = old_author AND status = 'active'
       )
     WHERE id = old_author;
  END IF;

  UPDATE public.profiles
     SET posts_count = (
       SELECT count(*) FROM public.posts
        WHERE author_id = new_author AND status = 'active'
     )
   WHERE id = new_author;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS posts_sync_profile_count ON public.posts;
CREATE TRIGGER posts_sync_profile_count
AFTER INSERT OR DELETE OR UPDATE OF author_id, status
ON public.posts
FOR EACH ROW
EXECUTE FUNCTION private.sync_videogram_post_count();

UPDATE public.profiles p
   SET posts_count = (
     SELECT count(*)
       FROM public.posts post
      WHERE post.author_id = p.id
        AND post.status = 'active'
   );
