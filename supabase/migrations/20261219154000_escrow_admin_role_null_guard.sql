-- Reject null or missing admin roles in escrow dispute resolution.
begin;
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
  if coalesce(v_role,'') not in ('super_admin','finance_admin') then raise exception 'Finance admin permission required'; end if;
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
end; $function$;
revoke all on function public.videogram_admin_resolve_escrow_order(uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.videogram_admin_resolve_escrow_order(uuid,uuid,text,text) to service_role;
commit;
