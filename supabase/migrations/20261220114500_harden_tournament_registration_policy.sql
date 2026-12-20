-- Registration insert must follow event approval mode, capacity, deadlines, and free-only rules.
drop policy if exists registrations_insert_self on public.tournament_registrations;
create policy registrations_insert_self on public.tournament_registrations
for insert to authenticated
with check (
 player_uid=(select auth.uid())
 and exists (
  select 1 from public.tournaments t
  where t.id=tournament_registrations.tournament_id
   and t.status not in ('draft','closed','completed','cancelled','paused')
   and t.entry_fee_minor_units=0
   and t.is_cash_prize=false
   and (t.registration_deadline is null or t.registration_deadline>now())
   and tournament_registrations.status=case when t.approval_required then 'pending' else 'approved' end
   and (select count(*) from public.tournament_registrations r where r.tournament_id=t.id and r.status='approved') < t.max_participants
 )
);
