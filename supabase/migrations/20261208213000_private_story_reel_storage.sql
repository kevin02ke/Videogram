-- Private media access for Stories and Reels.
-- Files stay in VideogramPrivate; storage SELECT is granted only when the
-- matching story/reel is visible through its existing audience helper.
DROP POLICY IF EXISTS videogram_private_story_reel_read ON storage.objects;
CREATE POLICY videogram_private_story_reel_read
ON storage.objects FOR SELECT TO authenticated
USING (
  bucket_id = 'VideogramPrivate'
  AND (
    (
      (storage.foldername(name))[1] = 'stories'
      AND EXISTS (
        SELECT 1 FROM public.stories s
        WHERE s.storage_path = storage.objects.name
          AND s.status = 'active'
          AND s.expires_at > now()
          AND private.can_view_videogram_story(s.author_id, s.audience_type, s.hidden_from_user_ids)
      )
    )
    OR
    (
      (storage.foldername(name))[1] = 'reels'
      AND EXISTS (
        SELECT 1 FROM public.reels r
        WHERE r.storage_path = storage.objects.name
          AND r.status = 'active'
          AND private.can_view_videogram_reel(r.author_id, r.visibility)
      )
    )
  )
);

DROP POLICY IF EXISTS videogram_private_story_reel_upload ON storage.objects;
CREATE POLICY videogram_private_story_reel_upload
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'VideogramPrivate'
  AND (storage.foldername(name))[1] IN ('stories', 'reels')
  AND (storage.foldername(name))[2] = (SELECT auth.uid())::text
);

DROP POLICY IF EXISTS videogram_private_story_reel_delete ON storage.objects;
CREATE POLICY videogram_private_story_reel_delete
ON storage.objects FOR DELETE TO authenticated
USING (
  bucket_id = 'VideogramPrivate'
  AND (storage.foldername(name))[1] IN ('stories', 'reels')
  AND (storage.foldername(name))[2] = (SELECT auth.uid())::text
);
