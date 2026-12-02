-- Keep public.profiles.followers_count and public.profiles.following_count
-- automatically synchronized with public.community_follows and backfill all
-- existing profile rows so counts are accurate immediately on boot without
-- requiring per-profile COUNT(*) queries.
--
-- Rollback notes:
--   DROP TRIGGER IF EXISTS trg_sync_profile_follow_counts ON public.community_follows;
--   DROP FUNCTION IF EXISTS public.sync_profile_follow_counts();

CREATE OR REPLACE FUNCTION public.sync_profile_follow_counts()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.following_id IS NOT NULL THEN
      UPDATE public.profiles
         SET followers_count = COALESCE(followers_count, 0) + 1
       WHERE id = NEW.following_id;
    END IF;
    IF NEW.follower_id IS NOT NULL THEN
      UPDATE public.profiles
         SET following_count = COALESCE(following_count, 0) + 1
       WHERE id = NEW.follower_id;
    END IF;
    RETURN NEW;
  ELSIF TG_OP = 'DELETE' THEN
    IF OLD.following_id IS NOT NULL THEN
      UPDATE public.profiles
         SET followers_count = GREATEST(0, COALESCE(followers_count, 0) - 1)
       WHERE id = OLD.following_id;
    END IF;
    IF OLD.follower_id IS NOT NULL THEN
      UPDATE public.profiles
         SET following_count = GREATEST(0, COALESCE(following_count, 0) - 1)
       WHERE id = OLD.follower_id;
    END IF;
    RETURN OLD;
  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.following_id IS DISTINCT FROM NEW.following_id THEN
      IF OLD.following_id IS NOT NULL THEN
        UPDATE public.profiles
           SET followers_count = GREATEST(0, COALESCE(followers_count, 0) - 1)
         WHERE id = OLD.following_id;
      END IF;
      IF NEW.following_id IS NOT NULL THEN
        UPDATE public.profiles
           SET followers_count = COALESCE(followers_count, 0) + 1
         WHERE id = NEW.following_id;
      END IF;
    END IF;
    IF OLD.follower_id IS DISTINCT FROM NEW.follower_id THEN
      IF OLD.follower_id IS NOT NULL THEN
        UPDATE public.profiles
           SET following_count = GREATEST(0, COALESCE(following_count, 0) - 1)
         WHERE id = OLD.follower_id;
      END IF;
      IF NEW.follower_id IS NOT NULL THEN
        UPDATE public.profiles
           SET following_count = COALESCE(following_count, 0) + 1
         WHERE id = NEW.follower_id;
      END IF;
    END IF;
    RETURN NEW;
  END IF;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.sync_profile_follow_counts() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_sync_profile_follow_counts ON public.community_follows;

CREATE TRIGGER trg_sync_profile_follow_counts
AFTER INSERT OR DELETE OR UPDATE OF follower_id, following_id
ON public.community_follows
FOR EACH ROW
EXECUTE FUNCTION public.sync_profile_follow_counts();

-- Backfill accurate followers_count and following_count across all profiles.
WITH follower_totals AS (
  SELECT following_id AS user_id, COUNT(*)::int AS cnt
    FROM public.community_follows
   WHERE following_id IS NOT NULL
   GROUP BY following_id
),
following_totals AS (
  SELECT follower_id AS user_id, COUNT(*)::int AS cnt
    FROM public.community_follows
   WHERE follower_id IS NOT NULL
   GROUP BY follower_id
)
UPDATE public.profiles AS p
   SET followers_count = COALESCE(fl.cnt, 0),
       following_count = COALESCE(fg.cnt, 0)
  FROM (SELECT id FROM public.profiles) AS ids
  LEFT JOIN follower_totals AS fl ON fl.user_id = ids.id
  LEFT JOIN following_totals AS fg ON fg.user_id = ids.id
 WHERE p.id = ids.id
   AND (
     COALESCE(p.followers_count, -1) IS DISTINCT FROM COALESCE(fl.cnt, 0)
     OR COALESCE(p.following_count, -1) IS DISTINCT FROM COALESCE(fg.cnt, 0)
   );
