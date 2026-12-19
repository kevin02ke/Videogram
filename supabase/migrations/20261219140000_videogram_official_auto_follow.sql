-- Videogram Official developer profile and opt-in transparent auto-follow on account creation.
-- The account remains a normal user role; this does not grant admin privileges.
begin;

update public.profiles
set full_name = 'Videogram Official',
    bio = 'Official developer account for Videogram. Platform updates and new features. Developed and maintained by Z3x Team.',
    verified_badge = true
where id = 'ed78365d-e727-4040-943d-51fd51b37fbd'
  and username = 'mastermindz';

create or replace function public.auto_follow_videogram_official()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.id <> 'ed78365d-e727-4040-943d-51fd51b37fbd'::uuid then
    insert into public.follows (follower_id, following_id, status)
    values (new.id, 'ed78365d-e727-4040-943d-51fd51b37fbd'::uuid, 'accepted')
    on conflict (follower_id, following_id) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists profiles_auto_follow_videogram_official on public.profiles;
create trigger profiles_auto_follow_videogram_official
after insert on public.profiles
for each row execute function public.auto_follow_videogram_official();

commit;