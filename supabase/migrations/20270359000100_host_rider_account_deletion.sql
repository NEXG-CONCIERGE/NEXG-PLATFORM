-- Hosts and riders can delete their account in the app (owner, 30 Nov 2026: "when you delete your account, it will
-- take you back to the sign in or the sign up page, like just that").
--
-- Until now any sign-in with a host_user row got `host_account` ("email NexG support") and any rider got
-- `business_account`, whatever state they were in, so store reviewers could not delete a host or rider account. Now
-- they delete on the spot like a customer, unless something is still open:
--   * host_upcoming_stay: a stay at one of their listings is held, booked or under way and has not checked out;
--   * host_unpaid_invoice: a NexG invoice to the host is sent, due or overdue;
--   * rider_active_delivery: a dispatch job is assigned to them and not ended, they are on a trip, or a disposal waits;
--   * rider_cash_on_hand: rider.cash_on_hand is above 0;
--   * rider_payout_pending: money is unpaid (weekly-run riders by fn_rider_unpaid's earnings and adjustments, others by
--     fn_rider_payout_owed, as rpc_rider_payout_request decides), a payout request is pending or approved, a payout is
--     held, sending or failed, or a Paystack rider transfer is open or pending. Test earnings never block.
-- The host checks apply only to a host this sign-in is the last owner of; managers, and owners with a co-owner, just
-- leave, and so do a shop's members who are not its last owner (folded in from #262, Play Console chat).
-- On deletion (authz.account_deletion_close_work): the last owner's host is offboarded and its properties and units are
-- unlisted and archived. A rider's pending offers are withdrawn, their devices, map shares and phone changes go, and
-- the rider row is offboarded with their name, phone, email, payout number, plate and location taken out; it stays for
-- finance, and its user_id empties with the sign-in (its foreign key). A shop's last owner, staff, hotel and partner
-- sign-ins still get `business_account`. rpc_my_account_deletion keeps its shape; its lists say what happens.
--
-- Rollback: re-run fn_customer_deletion_blockers, rpc_my_account_deletion and rpc_my_account_deletion_request from
-- 20270330000100 and drop authz.account_deletion_close_work. Hosts and riders already closed stay closed.

/* What closes with a host's or rider's sign-in. Only the deletion request calls it, after its blockers said nothing is
   open. */
create or replace function authz.account_deletion_close_work(p_user uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_hosts uuid[];
  v_riders integer := 0;
  v_rider uuid;
begin
  select coalesce(array_agg(hu.host_id), '{}') into v_hosts from public.host_user hu
   where hu.user_id = p_user and hu.role = 'owner'
     and not exists (select 1 from public.host_user o
                      where o.host_id = hu.host_id and o.role = 'owner' and o.user_id <> p_user);

  if cardinality(v_hosts) > 0 then
    update public.unit set listed = false, host_published = false, status = 'archived',
           archived_at = coalesce(archived_at, now())
     where host_id = any (v_hosts);
    update public.property set listed = false, archived_at = coalesce(archived_at, now())
     where host_id = any (v_hosts);
    update public.host set status = 'offboarded', status_reason = 'The owner deleted their account in the app.'
     where id = any (v_hosts) and status <> 'offboarded';
  end if;

  select r.id into v_rider from public.rider r where r.user_id = p_user;
  if v_rider is not null then
    update dispatch.offer set outcome = 'withdrawn', responded_at = coalesce(responded_at, now())
     where rider_id = v_rider and outcome = 'pending';
    delete from dispatch.maps_rider_share where rider_id = v_rider;
    delete from public.rider_device where rider_id = v_rider;
    delete from public.rider_phone_change where rider_id = v_rider;
    /* The row stays for finance (earnings, payouts, cash, deliveries), without who they were. The phone must stay
       unique and E.164, so it becomes a number no phone has. */
    update public.rider
       set status = 'offboarded', offboarded_at = coalesce(offboarded_at, now()),
           status_reason = 'The rider deleted their account in the app.', presence = 'offline',
           can_receive_offers = false,
           first_name = '[Deleted rider]', last_name = null, email = null, payout_msisdn = null,
           last_location = null, plate_no = case when plate_no is null then null else '[removed]' end,
           phone = '+999' || lpad(((('x' || substr(md5(id::text), 1, 12))::bit(48)::bigint) % 100000000000)::text, 11, '0')
     where id = v_rider;
    v_riders := 1;
  end if;

  return jsonb_build_object('hosts_closed', cardinality(v_hosts), 'rider_offboarded', v_riders > 0);
end;
$$;
revoke all on function authz.account_deletion_close_work(uuid) from public, anon, authenticated;

/* As 20270330000100: hosts and riders are deleted like customers once nothing is open. */
create or replace function public.fn_customer_deletion_blockers(p_user_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with me as (
    select g.id as guest_id from public.guest g where g.user_id = p_user_id and g.anonymised_at is null
  ), mine_host as (
    /* Hosts this is the last owner of. Managers, and owners with a co-owner, just leave (their host_user row goes). */
    select hu.host_id from public.host_user hu
     where hu.user_id = p_user_id and hu.role = 'owner'
       and not exists (select 1 from public.host_user o
                        where o.host_id = hu.host_id and o.role = 'owner' and o.user_id <> p_user_id)
  ), mine_rider as (
    select r.id as rider_id, r.cash_on_hand, r.presence from public.rider r
     where r.user_id = p_user_id and r.offboarded_at is null
  )
  select jsonb_strip_nulls(jsonb_build_object(
    'active_order', case when exists (
        select 1 from public."order" o join me on o.guest_id = me.guest_id
         where o.stage in ('placed', 'confirmed', 'preparing', 'ready', 'picked_up', 'arriving', 'disputed')
           /* An order never paid for, still waiting at 'placed', is cancelled with the account. */
           and not (o.stage = 'placed' and o.payment_status in ('pending', 'failed'))
      ) then 'You have an order in progress. You can delete your account once it is delivered or cancelled.' end,
    'unsettled_payment', case when exists (
        select 1 from public."order" o join me on o.guest_id = me.guest_id
         where o.payment_status = 'authorised' and o.stage not in ('cancelled', 'refunded')
      ) or exists (
        select 1 from public.payment p join me on p.guest_id = me.guest_id
         where p.state in ('pending', 'authorised') and p.created_at > now() - interval '30 minutes'
      ) then 'A payment is still being processed. Try again in a few minutes.' end,
    'pending_refund', case when exists (
        select 1 from public.refund r join public."order" o on o.id = r.order_id join me on o.guest_id = me.guest_id
         where r.status in ('requested', 'awaiting_approval', 'approved')
      ) then 'A refund to you is still on its way. You can delete your account once it has been paid.' end,
    'upcoming_booking', case when exists (
        select 1 from public.booking b
         where b.guest_user_id = p_user_id and b.status in ('pending', 'confirmed') and b.ends_at > now()
      ) then 'You have an upcoming booking. Cancel it or wait until it has passed.' end,
    'upcoming_stay', case when exists (
        select 1 from public.stay st
         where st.guest_user_id = p_user_id and st.status in ('held', 'booked', 'in_stay') and st.check_out > now()
      ) then 'You have an upcoming stay. Cancel it or wait until you have checked out.' end,
    'open_dispute', case when exists (
        select 1 from public.dispute d
         where d.guest_user_id = p_user_id and d.status in ('open', 'awaiting_merchant')
      ) then 'An open dispute or refund must close first.' end,
    /* A host whose last sign-in this is: its listings close with the account, so nothing may still be running. */
    'host_upcoming_stay', case when exists (
        select 1 from public.stay st join mine_host h on h.host_id = st.host_id
         where st.status in ('held', 'booked', 'in_stay') and st.check_out > now()
      ) then 'A guest has an upcoming stay at one of your listings. You can delete your account once it has ended or been cancelled.' end,
    'host_unpaid_invoice', case when exists (
        select 1 from public.host_invoice i join mine_host h on h.host_id = i.host_id
         where i.status in ('sent', 'due', 'overdue')
      ) then 'An invoice from NexG is still unpaid. You can delete your account once it is settled.' end,
    /* A rider: no delivery under way, no cash still to hand in, nothing still to be paid out. */
    'rider_active_delivery', case when exists (
        select 1 from dispatch.job j join mine_rider r on r.rider_id = j.assigned_rider_id
         where j.state in ('assigned', 'manual_assigned') and j.ended_at is null
      ) or exists (select 1 from mine_rider r where r.presence::text = 'on_trip')
        or exists (
        select 1 from public.order_disposal d join mine_rider r on r.rider_id = d.rider_id where d.status = 'pending'
      ) then 'You have a delivery in progress. You can delete your account once it is finished.' end,
    'rider_cash_on_hand', case when exists (select 1 from mine_rider r where r.cash_on_hand > 0)
      then 'You still hold cash collected from customers. Hand it in first, then you can delete your account.' end,
    'rider_payout_pending', case when exists (
        /* As rpc_rider_payout_request (20270310000100): a weekly-run rider by fn_rider_unpaid, others by the ledger. */
        select 1 from mine_rider r
         where case when public.fn_rider_payout_mode(r.rider_id) = 'run'
                    then (select (u ->> 'earnedKes')::bigint + (u ->> 'adjustmentsKes')::bigint
                            from public.fn_rider_unpaid(r.rider_id) u) > 0
                    else public.fn_rider_payout_owed(r.rider_id, now()) > 0 end
      ) or exists (
        select 1 from public.rider_payout_request q join mine_rider r on r.rider_id = q.rider_id
         where q.status in ('pending', 'approved')
      ) or exists (
        select 1 from public.rider_payout p join mine_rider r on r.rider_id = p.rider_id
         where p.state in ('held', 'sending', 'failed') and not p.is_test
      ) or exists (
        select 1 from public.paystack_transfer t join mine_rider r on r.rider_id = t.party_id
         where t.kind = 'rider_payout' and t.state in ('opened', 'pending')
      ) then 'We pay what you are owed in the next payout. Then you can delete your account.' end,
    /* These sign-ins own business records, or records with no delete rule. */
    /* A shop's last owner (#262): its other members just leave. The other ties own records with no delete rule. */
    'business_account', case when exists (
          select 1 from public.merchant_user mu
           where mu.user_id = p_user_id and mu.role = 'owner'
             and not exists (select 1 from public.merchant_user o
                              where o.merchant_id = mu.merchant_id and o.role = 'owner' and o.user_id <> p_user_id))
        or exists (select 1 from public.staff_user s where s.user_id = p_user_id)
        or exists (select 1 from public.hotel_user h where h.user_id = p_user_id)
        or exists (select 1 from public.experience_partner e where e.portal_user_id = p_user_id)
        or exists (select 1 from public.merchant_application_submission a where a.submitted_by = p_user_id)
        or exists (select 1 from public.merchant_application_operation a where a.actor_id = p_user_id)
        or exists (select 1 from public.merchant_application_payout a where a.declared_by = p_user_id)
        or exists (select 1 from public.connector_connection_consent cc where cc.agreed_by = p_user_id)
        or exists (select 1 from public.feature_flag f where f.updated_by = p_user_id)
      then 'This sign-in owns a business on its own, or is used for a staff or partner account. Contact NexG support to close it.' end
  ))
$$;
revoke execute on function public.fn_customer_deletion_blockers(uuid) from public, anon, authenticated;

/* As 20270330000100, saying what happens to a host's listings and a rider's profile. */
create or replace function public.rpc_my_account_deletion()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me uuid := (select auth.uid());
  v_blockers jsonb;
  v_request public.data_request;
  v_host boolean;
  v_rider boolean;
begin
  if v_me is null then
    raise exception 'Sign in to manage your account.' using errcode = '42501';
  end if;
  v_blockers := public.fn_customer_deletion_blockers(v_me);
  v_host := exists (select 1 from public.host_user h where h.user_id = v_me);
  v_rider := exists (select 1 from public.rider r where r.user_id = v_me);
  select dr.* into v_request from public.data_request dr
    left join public.guest g on g.id = dr.guest_id
   where dr.kind = 'erasure'
     and (g.user_id = v_me or dr.requester_email = (select u.email from auth.users u where u.id = v_me))
   order by dr.received_at desc limit 1;
  return jsonb_build_object(
    'eligible', v_blockers = '{}'::jsonb,
    'blockers', v_blockers,
    'deleted', jsonb_build_array(
      'Your sign-in, so you can no longer sign in with it',
      'Your name and phone number on your customer record',
      'Your saved places and delivery addresses',
      'Your saved items, preferences and notifications',
      'Delivery addresses and notes on your past orders',
      'Orders you placed but never paid for')
      || case when v_host then jsonb_build_array(
           'Your access to your host account. If you are its only owner, its listings are taken down and it is closed')
         else '[]'::jsonb end
      || case when v_rider then jsonb_build_array(
           'Your rider profile: your name, phone, email, payout number and devices. You get no more delivery offers')
         else '[]'::jsonb end,
    'kept', jsonb_build_array(
      'Receipts and payment records, for 7 years as Kenyan tax law requires, with your name, phone and addresses removed',
      'Reviews you wrote, shown without your name',
      'Support conversations, without your sign-in',
      'Messages you sent in trip groups and stay chats, shown as from a former member. Trip groups you run are closed',
      'Safety reports you sent, or that were sent about your messages')
      || case when v_host then jsonb_build_array(
           'Past stays, invoices and payments of a closed host account, for 7 years as Kenyan tax law requires')
         else '[]'::jsonb end
      || case when v_rider then jsonb_build_array(
           'Your deliveries, earnings and payouts, for 7 years as Kenyan tax law requires')
         else '[]'::jsonb end,
    'retention', 'Receipts and payment records are kept for 7 years, as Kenyan tax law requires, with your name, phone and addresses removed. Chat messages and safety reports are kept without your sign-in. Everything else is deleted.',
    'request', case when v_request.id is null then null else jsonb_build_object(
      'id', v_request.id, 'status', v_request.status, 'received_at', v_request.received_at,
      'fulfilled_at', v_request.fulfilled_at) end
  );
end;
$$;
revoke execute on function public.rpc_my_account_deletion() from public, anon;
grant execute on function public.rpc_my_account_deletion() to authenticated;

/* As 20270330000100, closing a host account and a rider profile before the sign-in goes. */
create or replace function public.rpc_my_account_deletion_request()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me uuid := (select auth.uid());
  v_email text;
  v_guest uuid;
  v_blockers jsonb;
  v_request public.data_request;
  v_cancelled integer := 0;
  v_groups integer := 0;
  v_work jsonb;
begin
  if v_me is null then
    raise exception 'Sign in to delete your account.' using errcode = '42501';
  end if;
  select u.email into v_email from auth.users u where u.id = v_me;
  select g.id into v_guest from public.guest g where g.user_id = v_me and g.anonymised_at is null;

  v_blockers := public.fn_customer_deletion_blockers(v_me);
  if v_blockers <> '{}'::jsonb then
    raise exception '%', (select string_agg(value #>> '{}', ' ') from jsonb_each(v_blockers))
      using errcode = 'check_violation';
  end if;

  insert into public.data_request (guest_id, requester_email, kind, status, channel,
    identity_verified_at, identity_method, blocking_reasons)
  values (v_guest, v_email, 'erasure', 'in_progress', 'app', now(), 'signed_in', '{}'::jsonb)
  returning * into v_request;

  if v_guest is not null then
    /* Orders never paid for go with the account. */
    with gone as (
      update public."order"
         set stage = 'cancelled', cancelled_at = now(), cancel_reason_code = 'account_deleted'
       where guest_id = v_guest and stage = 'placed' and payment_status in ('pending', 'failed')
      returning id)
    insert into public.order_event (order_id, kind, title, actor_type)
    select id, 'cancelled', 'Cancelled: the customer deleted their account', 'system' from gone;
    get diagnostics v_cancelled = row_count;

    delete from public.guest_place where guest_id = v_guest;
    /* Orders stay (finance), without where they went or the customer's words about it. */
    update public."order"
       set dropoff_note = null, dropoff_point = null,
           dropoff_label = 'Removed at the customer''s request'
     where guest_id = v_guest;
    perform public.fn_anonymise_guest(v_guest);
  end if;

  v_groups := authz.account_deletion_leave_chats(v_me);
  v_work := authz.account_deletion_close_work(v_me);
  /* A document accepted as a person must name them (legal_acceptance_has_one_subject), so it goes with them. */
  delete from public.legal_acceptance where user_id = v_me;

  update public.data_request set status = 'fulfilled', fulfilled_at = now(), requester_email = null
   where id = v_request.id returning * into v_request;

  perform audit.log('guest'::public.actor_type, 'support', 'account.deleted_by_customer',
    p_actor_id => v_me, p_target_type => 'data_request', p_target_id => v_request.id,
    p_after => jsonb_build_object('guest_anonymised', v_guest is not null,
                                  'unpaid_orders_cancelled', v_cancelled,
                                  'trip_groups_closed', v_groups) || v_work,
    p_severity => 'high'::public.audit_severity);

  /* Last: the sign-in itself. Saved items, preferences, notifications, their own block list, group membership and
     push subscriptions cascade; bookings, disputes, reviews, tickets, groups and reports keep their history with the
     link set to null. */
  delete from auth.users where id = v_me;

  return jsonb_build_object('ok', true, 'request_id', v_request.id, 'status', 'fulfilled');
end;
$$;
revoke execute on function public.rpc_my_account_deletion_request() from public, anon;
grant execute on function public.rpc_my_account_deletion_request() to authenticated;
