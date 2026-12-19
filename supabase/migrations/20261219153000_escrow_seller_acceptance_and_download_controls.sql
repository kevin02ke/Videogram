-- Seller acceptance, safer escrow transitions, and creator-controlled Reel downloads.
begin;
alter table public.escrow_orders drop constraint if exists escrow_orders_status_check;
alter table public.escrow_orders add constraint escrow_orders_status_check check (status in ('funded','accepted','released','refunded','disputed'));
alter table public.escrow_events drop constraint if exists escrow_events_event_type_check;
alter table public.escrow_events add constraint escrow_events_event_type_check check (event_type in ('funded','accepted','released','refunded','disputed','admin_released','admin_refunded'));
alter table public.reels add column if not exists allow_downloads boolean not null default true;
CREATE OR REPLACE FUNCTION public.videogram_accept_escrow_order(p_escrow_id uuid, p_actor_uid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_order public.escrow_orders%rowtype;
begin
  select * into v_order from public.escrow_orders where id=p_escrow_id for update;
  if not found then raise exception 'Escrow order not found'; end if;
  if p_actor_uid<>v_order.seller_uid then raise exception 'Only the seller can accept this escrow order'; end if;
  if v_order.status<>'funded' then raise exception 'Escrow order is not awaiting seller acceptance'; end if;
  update public.escrow_orders set status='accepted',updated_at=now() where id=v_order.id;
  insert into public.escrow_events(escrow_id,actor_uid,event_type,note)
    values(v_order.id,p_actor_uid,'accepted','Seller accepted the escrow order terms.');
  return jsonb_build_object('id',v_order.id,'status','accepted');
end; $function$;

CREATE OR REPLACE FUNCTION public.videogram_dispute_escrow_order(p_escrow_id uuid, p_actor_uid uuid, p_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_order public.escrow_orders%rowtype;
begin
  select * into v_order from public.escrow_orders where id=p_escrow_id for update;
  if not found then raise exception 'Escrow order not found'; end if;
  if p_actor_uid not in (v_order.buyer_uid,v_order.seller_uid) then raise exception 'Only escrow participants can open a dispute'; end if;
  if v_order.status not in ('funded','accepted') then raise exception 'Escrow cannot be disputed in its current state'; end if;
  update public.escrow_orders set status='disputed',disputed_at=now(),updated_at=now() where id=v_order.id;
  insert into public.escrow_events(escrow_id,actor_uid,event_type,note)
  values(v_order.id,p_actor_uid,'disputed',left(trim(coalesce(p_note,'')),2000));
  return jsonb_build_object('id',v_order.id,'status','disputed');
end; $function$;

CREATE OR REPLACE FUNCTION public.videogram_release_escrow_order(p_escrow_id uuid, p_actor_uid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_order public.escrow_orders%rowtype;
  v_buyer_available bigint;
  v_buyer_held bigint;
  v_seller_available bigint;
  v_seller_status text;
begin
  select * into v_order from public.escrow_orders where id=p_escrow_id for update;
  if not found then raise exception 'Escrow order not found'; end if;
  if p_actor_uid<>v_order.buyer_uid then raise exception 'Only the buyer can release escrow'; end if;
  if v_order.status<>'accepted' then raise exception 'Escrow must be accepted by the seller before release'; end if;
  select available_minor_units,held_escrow_minor_units into v_buyer_available,v_buyer_held
    from public.wallet_accounts where uid=v_order.buyer_uid::text for update;
  if not found or v_buyer_held<v_order.amount_minor_units then raise exception 'Held wallet balance is inconsistent'; end if;
  insert into public.wallet_accounts(uid,currency,available_minor_units,held_escrow_minor_units,status)
    values(v_order.seller_uid::text,'KES',0,0,'active') on conflict(uid) do nothing;
  select available_minor_units,status into v_seller_available,v_seller_status
    from public.wallet_accounts where uid=v_order.seller_uid::text for update;
  if v_seller_status<>'active' then raise exception 'Seller wallet is not active'; end if;
  update public.wallet_accounts set held_escrow_minor_units=held_escrow_minor_units-v_order.amount_minor_units,updated_at=now()
    where uid=v_order.buyer_uid::text;
  update public.wallet_accounts set available_minor_units=available_minor_units+v_order.amount_minor_units,updated_at=now()
    where uid=v_order.seller_uid::text;
  insert into public.wallet_ledger(id,entry_id,uid,transaction_id,entry_type,amount_minor_units,balance_before_minor_units,balance_after_minor_units,idempotency_key,reference,description,created_by_uid)
  values(gen_random_uuid()::text,'escrow-release-seller-'||v_order.id,v_order.seller_uid::text,v_order.id::text,'credit',
    v_order.amount_minor_units,v_seller_available,v_seller_available+v_order.amount_minor_units,'escrow-release-seller-'||v_order.id,
    'Escrow released',v_order.title,p_actor_uid::text);
  insert into public.wallet_ledger(id,entry_id,uid,transaction_id,entry_type,amount_minor_units,balance_before_minor_units,balance_after_minor_units,idempotency_key,reference,description,created_by_uid)
  values(gen_random_uuid()::text,'escrow-release-buyer-'||v_order.id,v_order.buyer_uid::text,v_order.id::text,'escrow_release',
    v_order.amount_minor_units,v_buyer_available,v_buyer_available,'escrow-release-buyer-'||v_order.id,
    'Escrow released',v_order.title,p_actor_uid::text);
  update public.escrow_orders set status='released',released_at=now(),updated_at=now() where id=v_order.id;
  insert into public.escrow_events(escrow_id,actor_uid,event_type,note) values(v_order.id,p_actor_uid,'released','Buyer approved release to seller.');
  return jsonb_build_object('id',v_order.id,'status','released');
end; $function$;
revoke all on function public.videogram_accept_escrow_order(uuid,uuid) from public,anon,authenticated;
revoke all on function public.videogram_release_escrow_order(uuid,uuid) from public,anon,authenticated;
revoke all on function public.videogram_dispute_escrow_order(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.videogram_accept_escrow_order(uuid,uuid) to service_role;
grant execute on function public.videogram_release_escrow_order(uuid,uuid) to service_role;
grant execute on function public.videogram_dispute_escrow_order(uuid,uuid,text) to service_role;
commit;
