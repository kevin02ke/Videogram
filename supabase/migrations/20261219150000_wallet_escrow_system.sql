-- Videogram wallet-backed escrow with atomic balance movements and participant RLS.
begin;
create table if not exists public.escrow_orders (
  id uuid primary key default gen_random_uuid(),
  buyer_uid uuid not null references public.profiles(id) on delete restrict,
  seller_uid uuid not null references public.profiles(id) on delete restrict,
  title text not null check (char_length(trim(title)) between 3 and 140),
  description text not null default '' check (char_length(description) <= 5000),
  amount_minor_units bigint not null check (amount_minor_units > 0),
  currency text not null default 'KES' check (currency = 'KES'),
  status text not null default 'funded' check (status in ('funded','released','refunded','disputed')),
  idempotency_key text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  released_at timestamptz,
  refunded_at timestamptz,
  disputed_at timestamptz,
  unique (buyer_uid, idempotency_key),
  check (buyer_uid <> seller_uid)
);
create index if not exists escrow_orders_buyer_recent_idx on public.escrow_orders(buyer_uid,created_at desc);
create index if not exists escrow_orders_seller_recent_idx on public.escrow_orders(seller_uid,created_at desc);
create table if not exists public.escrow_events (
  id uuid primary key default gen_random_uuid(),
  escrow_id uuid not null references public.escrow_orders(id) on delete cascade,
  actor_uid uuid not null references public.profiles(id) on delete restrict,
  event_type text not null check (event_type in ('funded','released','refunded','disputed','admin_released','admin_refunded')),
  note text not null default '' check (char_length(note) <= 2000),
  created_at timestamptz not null default now()
);
create index if not exists escrow_events_order_recent_idx on public.escrow_events(escrow_id,created_at desc);
alter table public.escrow_orders enable row level security;
alter table public.escrow_events enable row level security;
drop policy if exists "escrow orders visible to participants" on public.escrow_orders;
create policy "escrow orders visible to participants" on public.escrow_orders
for select to authenticated using (buyer_uid=auth.uid() or seller_uid=auth.uid());
drop policy if exists "escrow events visible to participants" on public.escrow_events;
create policy "escrow events visible to participants" on public.escrow_events
for select to authenticated using (exists (
  select 1 from public.escrow_orders o where o.id=escrow_events.escrow_id
    and (o.buyer_uid=auth.uid() or o.seller_uid=auth.uid())
));
CREATE OR REPLACE FUNCTION public.videogram_admin_resolve_escrow_order(p_escrow_id uuid, p_admin_uid uuid, p_resolution text, p_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_order public.escrow_orders%rowtype;
  v_role text;
  v_buyer_available bigint;
  v_buyer_held bigint;
  v_seller_available bigint;
  v_seller_status text;
  v_event text;
begin
  select role into v_role from public.admin_roles where uid=p_admin_uid::text and active=true;
  if v_role not in ('super_admin','finance_admin') then raise exception 'Finance admin permission required'; end if;
  select * into v_order from public.escrow_orders where id=p_escrow_id for update;
  if not found then raise exception 'Escrow order not found'; end if;
  if v_order.status<>'disputed' then raise exception 'Only disputed escrow orders can be resolved'; end if;
  if p_resolution not in ('release','refund') then raise exception 'Resolution must be release or refund'; end if;
  select available_minor_units,held_escrow_minor_units into v_buyer_available,v_buyer_held
    from public.wallet_accounts where uid=v_order.buyer_uid::text for update;
  if not found or v_buyer_held<v_order.amount_minor_units then raise exception 'Held wallet balance is inconsistent'; end if;

  if p_resolution='release' then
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
    values(gen_random_uuid()::text,'escrow-admin-release-seller-'||v_order.id,v_order.seller_uid::text,v_order.id::text,'credit',
      v_order.amount_minor_units,v_seller_available,v_seller_available+v_order.amount_minor_units,'escrow-admin-release-seller-'||v_order.id,
      'Escrow admin release',v_order.title,p_admin_uid::text);
    update public.escrow_orders set status='released',released_at=now(),updated_at=now() where id=v_order.id;
    v_event:='admin_released';
  else
    update public.wallet_accounts set available_minor_units=available_minor_units+v_order.amount_minor_units,
      held_escrow_minor_units=held_escrow_minor_units-v_order.amount_minor_units,updated_at=now()
      where uid=v_order.buyer_uid::text;
    insert into public.wallet_ledger(id,entry_id,uid,transaction_id,entry_type,amount_minor_units,balance_before_minor_units,balance_after_minor_units,idempotency_key,reference,description,created_by_uid)
    values(gen_random_uuid()::text,'escrow-admin-refund-buyer-'||v_order.id,v_order.buyer_uid::text,v_order.id::text,'credit',
      v_order.amount_minor_units,v_buyer_available,v_buyer_available+v_order.amount_minor_units,'escrow-admin-refund-buyer-'||v_order.id,
      'Escrow admin refund',v_order.title,p_admin_uid::text);
    update public.escrow_orders set status='refunded',refunded_at=now(),updated_at=now() where id=v_order.id;
    v_event:='admin_refunded';
  end if;
  insert into public.escrow_events(escrow_id,actor_uid,event_type,note) values(v_order.id,p_admin_uid,v_event,left(trim(coalesce(p_note,'')),2000));
  return jsonb_build_object('id',v_order.id,'status',case when p_resolution='release' then 'released' else 'refunded' end);
end; $function$


CREATE OR REPLACE FUNCTION public.videogram_create_escrow_order(p_buyer_uid uuid, p_seller_uid uuid, p_amount_minor_units bigint, p_title text, p_description text, p_idempotency_key text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_order_id uuid;
  v_available bigint;
  v_wallet_status text;
  v_existing public.escrow_orders%rowtype;
  v_title text := trim(coalesce(p_title,''));
  v_key text := trim(coalesce(p_idempotency_key,''));
begin
  if p_buyer_uid is null or p_seller_uid is null or p_buyer_uid=p_seller_uid then
    raise exception 'Buyer and seller must be different valid accounts';
  end if;
  if p_amount_minor_units is null or p_amount_minor_units < 1 or p_amount_minor_units > 500000000 then
    raise exception 'Escrow amount is outside the allowed range';
  end if;
  if char_length(v_title) < 3 or char_length(v_title) > 140 or char_length(coalesce(p_description,'')) > 5000 then
    raise exception 'Escrow title or description is invalid';
  end if;
  if char_length(v_key) < 8 or char_length(v_key) > 128 then raise exception 'A valid idempotency key is required'; end if;
  if not exists(select 1 from public.profiles where id=p_buyer_uid and account_status='active') then
    raise exception 'Buyer account is unavailable';
  end if;
  if not exists(select 1 from public.profiles where id=p_seller_uid and account_status='active') then
    raise exception 'Seller account is unavailable';
  end if;
  select * into v_existing from public.escrow_orders where buyer_uid=p_buyer_uid and idempotency_key=v_key;
  if found then
    if v_existing.seller_uid<>p_seller_uid or v_existing.amount_minor_units<>p_amount_minor_units or v_existing.title<>v_title then
      raise exception 'Idempotency key already used for a different escrow';
    end if;
    return v_existing.id;
  end if;
  select available_minor_units,status into v_available,v_wallet_status
    from public.wallet_accounts where uid=p_buyer_uid::text for update;
  if not found then raise exception 'Buyer wallet is not initialized'; end if;
  if v_wallet_status<>'active' then raise exception 'Buyer wallet is not active'; end if;
  if v_available<p_amount_minor_units then raise exception 'Insufficient available wallet balance'; end if;

  v_order_id := gen_random_uuid();
  update public.wallet_accounts set
    available_minor_units=available_minor_units-p_amount_minor_units,
    held_escrow_minor_units=held_escrow_minor_units+p_amount_minor_units,
    updated_at=now()
  where uid=p_buyer_uid::text;

  insert into public.escrow_orders(id,buyer_uid,seller_uid,title,description,amount_minor_units,currency,status,idempotency_key)
  values(v_order_id,p_buyer_uid,p_seller_uid,v_title,trim(coalesce(p_description,'')),p_amount_minor_units,'KES','funded',v_key);

  insert into public.wallet_ledger(id,entry_id,uid,transaction_id,entry_type,amount_minor_units,
    balance_before_minor_units,balance_after_minor_units,idempotency_key,reference,description,created_by_uid)
  values(gen_random_uuid()::text,'escrow-fund-'||v_order_id,p_buyer_uid::text,v_order_id::text,'debit',
    p_amount_minor_units,v_available,v_available-p_amount_minor_units,'escrow-fund-'||v_order_id,
    'Escrow funding',v_title,p_buyer_uid::text);
  insert into public.escrow_events(escrow_id,actor_uid,event_type,note)
  values(v_order_id,p_buyer_uid,'funded','Funds reserved from buyer wallet.');
  return v_order_id;
end; $function$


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
  if v_order.status<>'funded' then raise exception 'Escrow cannot be disputed in its current state'; end if;
  update public.escrow_orders set status='disputed',disputed_at=now(),updated_at=now() where id=v_order.id;
  insert into public.escrow_events(escrow_id,actor_uid,event_type,note)
  values(v_order.id,p_actor_uid,'disputed',left(trim(coalesce(p_note,'')),2000));
  return jsonb_build_object('id',v_order.id,'status','disputed');
end; $function$


CREATE OR REPLACE FUNCTION public.videogram_refund_escrow_order(p_escrow_id uuid, p_actor_uid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_order public.escrow_orders%rowtype;
  v_available bigint;
  v_held bigint;
begin
  select * into v_order from public.escrow_orders where id=p_escrow_id for update;
  if not found then raise exception 'Escrow order not found'; end if;
  if p_actor_uid<>v_order.buyer_uid then raise exception 'Only the buyer can request a refund';
  end if;
  if v_order.status<>'funded' then raise exception 'Escrow cannot be refunded in its current state'; end if;
  select available_minor_units,held_escrow_minor_units into v_available,v_held
    from public.wallet_accounts where uid=v_order.buyer_uid::text for update;
  if not found or v_held<v_order.amount_minor_units then raise exception 'Held wallet balance is inconsistent'; end if;
  update public.wallet_accounts set
    available_minor_units=available_minor_units+v_order.amount_minor_units,
    held_escrow_minor_units=held_escrow_minor_units-v_order.amount_minor_units,
    updated_at=now()
  where uid=v_order.buyer_uid::text;
  insert into public.wallet_ledger(id,entry_id,uid,transaction_id,entry_type,amount_minor_units,balance_before_minor_units,balance_after_minor_units,idempotency_key,reference,description,created_by_uid)
  values(gen_random_uuid()::text,'escrow-refund-buyer-'||v_order.id,v_order.buyer_uid::text,v_order.id::text,'credit',
    v_order.amount_minor_units,v_available,v_available+v_order.amount_minor_units,'escrow-refund-buyer-'||v_order.id,
    'Escrow refund',v_order.title,p_actor_uid::text);
  update public.escrow_orders set status='refunded',refunded_at=now(),updated_at=now() where id=v_order.id;
  insert into public.escrow_events(escrow_id,actor_uid,event_type,note) values(v_order.id,p_actor_uid,'refunded','Buyer cancelled funded escrow and received wallet refund.');
  return jsonb_build_object('id',v_order.id,'status','refunded');
end; $function$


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
  if v_order.status<>'funded' then raise exception 'Escrow is not in a releasable state'; end if;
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
end; $function$

revoke all on function public.videogram_create_escrow_order(uuid,uuid,bigint,text,text,text) from public,anon,authenticated;
revoke all on function public.videogram_release_escrow_order(uuid,uuid) from public,anon,authenticated;
revoke all on function public.videogram_refund_escrow_order(uuid,uuid) from public,anon,authenticated;
revoke all on function public.videogram_dispute_escrow_order(uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.videogram_admin_resolve_escrow_order(uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.videogram_create_escrow_order(uuid,uuid,bigint,text,text,text) to service_role;
grant execute on function public.videogram_release_escrow_order(uuid,uuid) to service_role;
grant execute on function public.videogram_refund_escrow_order(uuid,uuid) to service_role;
grant execute on function public.videogram_dispute_escrow_order(uuid,uuid,text) to service_role;
grant execute on function public.videogram_admin_resolve_escrow_order(uuid,uuid,text,text) to service_role;
commit;
