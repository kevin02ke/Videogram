-- Videogram Verified subscriptions, wallet purchase and identity review lifecycle.
begin;
create table if not exists public.verified_subscriptions (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 tier_key text not null check (tier_key in ('verified_basic','verified_plus','verified_pro')),
 price_kes integer not null check (price_kes >= 134),
 status text not null default 'pending_review' check (status in ('pending_review','active','expired','cancelled','rejected')),
 verification_status text not null default 'pending' check (verification_status in ('pending','approved','rejected')),
 started_at timestamptz, expires_at timestamptz, created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create index if not exists verified_subscriptions_user_created_idx on public.verified_subscriptions(user_id,created_at desc);
create unique index if not exists verified_subscriptions_one_current_per_user on public.verified_subscriptions(user_id) where status in ('pending_review','active');
alter table public.verified_subscriptions enable row level security;
drop policy if exists "Users read own verified subscriptions" on public.verified_subscriptions;
create policy "Users read own verified subscriptions" on public.verified_subscriptions for select to authenticated using ((select auth.uid())=user_id);
revoke all on public.verified_subscriptions from anon,authenticated;
grant select on public.verified_subscriptions to authenticated;
create or replace function public.videogram_purchase_verified_subscription(p_tier_key text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare v_uid uuid:=auth.uid(); v_price integer; v_tier_name text; v_wallet public.wallet_accounts%rowtype; v_sub public.verified_subscriptions%rowtype;
begin
 if v_uid is null then raise exception 'Sign in required'; end if;
 select price_kes,tier_name into v_price,v_tier_name from (values ('verified_basic',134,'Verified Basic'),('verified_plus',399,'Verified Plus'),('verified_pro',799,'Verified Pro')) as tiers(tier_key,price_kes,tier_name) where tiers.tier_key=p_tier_key;
 if v_price is null then raise exception 'Unknown subscription tier'; end if;
 if exists(select 1 from public.verified_subscriptions where user_id=v_uid and status in ('pending_review','active') and (expires_at is null or expires_at>now())) then raise exception 'You already have an active or pending subscription'; end if;
 select * into v_wallet from public.wallet_accounts where uid=v_uid::text for update;
 if not found or v_wallet.status<>'active' then raise exception 'Wallet is unavailable'; end if;
 if v_wallet.available_minor_units<v_price*100 then raise exception 'Insufficient wallet balance. Add funds before subscribing.'; end if;
 update public.wallet_accounts set available_minor_units=available_minor_units-v_price*100,updated_at=now() where uid=v_uid::text;
 insert into public.verified_subscriptions(user_id,tier_key,price_kes,status,verification_status) values(v_uid,p_tier_key,v_price,'pending_review','pending') returning * into v_sub;
 insert into public.wallet_ledger(id,entry_id,uid,transaction_id,entry_type,amount_minor_units,balance_before_minor_units,balance_after_minor_units,idempotency_key,reference,description,created_by_uid)
 values(gen_random_uuid()::text,'verified-subscription-'||v_sub.id::text,v_uid::text,v_sub.id::text,'debit',v_price*100,v_wallet.available_minor_units,v_wallet.available_minor_units-v_price*100,'verified-subscription-'||v_sub.id::text,'Videogram Verified',v_tier_name||' subscription purchase - pending identity review',v_uid::text);
 return jsonb_build_object('subscriptionId',v_sub.id,'tier',p_tier_key,'priceKes',v_price,'status','pending_review','verificationStatus','pending','message','Subscription purchased. The verification review is pending.');
end; $$;
revoke all on function public.videogram_purchase_verified_subscription(text) from public,anon;
grant execute on function public.videogram_purchase_verified_subscription(text) to authenticated;
commit;
