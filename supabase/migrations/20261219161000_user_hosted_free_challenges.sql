-- Allow users to submit community tournaments/challenges for moderation, with no entry fees or cash prizes.
drop policy if exists tournaments_user_create_draft on public.tournaments;
create policy tournaments_user_create_draft on public.tournaments for insert to authenticated
with check (organizer_uid=(select auth.uid()) and status='draft' and entry_fee_minor_units=0 and is_cash_prize=false
and max_participants between 2 and 256 and min_participants between 2 and max_participants);
