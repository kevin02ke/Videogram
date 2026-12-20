-- Enforce post visibility and block rules in a single helper used by the table and storage policies.
create or replace function private.can_view_videogram_post(
  p_author_id uuid,
  p_visibility text,
  p_status text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null
    and p_status = 'active'
    and (
      p_author_id = auth.uid()
      or (
        not private.is_blocked_with(p_author_id)
        and exists (
          select 1 from public.profiles author
          where author.id = p_author_id
            and author.account_status = 'active'
        )
        and (
          (
            p_visibility = 'public'
            and exists (
              select 1 from public.profiles author
              where author.id = p_author_id
                and author.account_visibility = 'public'
            )
          )
          or private.is_following(p_author_id)
        )
      )
    );
$function$;

revoke all on function private.can_view_videogram_post(uuid, text, text) from public, anon;
grant execute on function private.can_view_videogram_post(uuid, text, text) to authenticated;

drop policy if exists "posts readable by permitted viewers" on public.posts;
create policy "posts readable by permitted viewers"
on public.posts for select to authenticated
using (private.can_view_videogram_post(author_id, visibility, status));

drop policy if exists "comments visible with post" on public.post_comments;
create policy "comments visible with post"
on public.post_comments for select to authenticated
using (
  status = 'active'
  and exists (
    select 1 from public.posts p
    where p.id = post_comments.post_id
      and private.can_view_videogram_post(p.author_id, p.visibility, p.status)
  )
);

drop policy if exists videogram_private_post_read on storage.objects;
create policy videogram_private_post_read
on storage.objects for select to authenticated
using (
  bucket_id = 'VideogramPrivate'
  and (storage.foldername(name))[1] = 'posts'
  and exists (
    select 1 from public.posts p
    where p.author_id::text = (storage.foldername(objects.name))[2]
      and p.media_storage_paths @> array[objects.name]
      and private.can_view_videogram_post(p.author_id, p.visibility, p.status)
  )
);

drop policy if exists videogram_private_post_upload on storage.objects;
create policy videogram_private_post_upload
on storage.objects for insert to authenticated
with check (
  bucket_id = 'VideogramPrivate'
  and (storage.foldername(name))[1] = 'posts'
  and (storage.foldername(name))[2] = (select auth.uid())::text
);

drop policy if exists videogram_private_post_delete on storage.objects;
create policy videogram_private_post_delete
on storage.objects for delete to authenticated
using (
  bucket_id = 'VideogramPrivate'
  and (storage.foldername(name))[1] = 'posts'
  and (storage.foldername(name))[2] = (select auth.uid())::text
);
