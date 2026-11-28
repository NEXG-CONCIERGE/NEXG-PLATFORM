-- A guest cancels their own NexG stay from the Stays app (owner, 28 Nov 2026: "i cannot cancel a stay").
--
-- This first version takes only a free cancellation: before check-in, while the host's cancellation policy
-- (stay.cancellation_terms, read by fn_stay_refund_pct) still gives the whole amount back. The stay is then
-- cancelled with its full refund due, the same change rpc_stay_cancel makes for staff with a full refund, so the
-- refund, the host's email (tg_stay_cancel_tells_host) and the statements follow the paths they already have.
-- Closer to check-in, when the policy keeps some or all of the money, the app says so and points the guest to their
-- host or NexG help; staff cancel those (rpc_stay_cancel).

-- Why the guest can't cancel this stay in the app now, in words for them, or null when they can.
create or replace function public.fn_stay_guest_can_cancel(p_stay public.stay, p_pct integer)
returns text
language sql
stable
set search_path to ''
as $$
  select case
    when p_stay.status = 'cancelled' then 'This stay is already cancelled.'
    when p_stay.status = 'in_stay' then 'You’ve checked in, so this stay can’t be cancelled in the app. Message your host or ask NexG help.'
    when p_stay.status <> 'booked' then 'This stay can’t be cancelled any more.'
    when p_stay.source is distinct from 'nexg' or coalesce(p_stay.paid_kes, 0) <= 0
      then 'This stay wasn’t paid through NexG, so it can’t be cancelled in the app. Message your host.'
    when now() >= p_stay.check_in
      then 'Check-in time has passed, so this stay can’t be cancelled in the app. Message your host or ask NexG help.'
    when coalesce(p_pct, 0) < 100
      then 'Free cancellation has ended for this stay. To cancel it now, message your host or ask NexG help.'
  end
$$;

-- What cancelling would do now, for the signed-in guest's own stay. Changes nothing.
create or replace function public.rpc_stay_guest_cancel_quote(p_stay_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $$
declare
  v_stay public.stay;
  v_pct integer;
  v_why text;
begin
  if auth.uid() is null then
    raise exception 'Sign in to cancel a stay.' using errcode = '42501';
  end if;
  select * into v_stay from public.stay where id = p_stay_id;
  if v_stay.id is null or v_stay.guest_user_id is distinct from auth.uid() then
    raise exception 'This stay is not yours.' using errcode = '42501';
  end if;
  v_pct := public.fn_stay_refund_pct(v_stay.cancellation_terms, v_stay.check_in, now());
  v_why := public.fn_stay_guest_can_cancel(v_stay, v_pct);
  return jsonb_build_object(
    'stay_id', v_stay.id,
    'status', v_stay.status,
    'paid_kes', v_stay.paid_kes,
    'refund_pct', v_pct,
    'refund_kes', case when v_why is null then v_stay.paid_kes else null end,
    'can_cancel', v_why is null,
    'reason', v_why);
end;
$$;

-- Cancels the signed-in guest's own stay when a free cancellation still applies, with its full refund due.
create or replace function public.rpc_stay_guest_cancel(p_stay_id uuid, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_stay public.stay;
  v_why text;
begin
  if auth.uid() is null then
    raise exception 'Sign in to cancel a stay.' using errcode = '42501';
  end if;
  -- Locked, so two presses can't both cancel it.
  select * into v_stay from public.stay where id = p_stay_id for update;
  if v_stay.id is null or v_stay.guest_user_id is distinct from auth.uid() then
    raise exception 'This stay is not yours.' using errcode = '42501';
  end if;
  v_why := public.fn_stay_guest_can_cancel(v_stay,
    public.fn_stay_refund_pct(v_stay.cancellation_terms, v_stay.check_in, now()));
  if v_why is not null then
    raise exception '%', v_why using errcode = '22023';
  end if;

  update public.stay set status = 'cancelled', updated_at = now(),
         refund_amount_kes = v_stay.paid_kes,
         cancellation_fee_kes = 0,
         refund_due_at = coalesce(refund_due_at, now())
   where id = p_stay_id returning * into v_stay;

  -- As in rpc_stay_cancel: a cancellation can clear somebody else's conflict flag.
  update public.stay s set conflict_flagged = exists (
    select 1 from public.stay o
     where o.unit_id = s.unit_id and o.id <> s.id
       and public.fn_stay_occupies(o.status, o.hold_expires_at)
       and o.check_in < s.check_out and o.check_out > s.check_in)
   where s.unit_id = v_stay.unit_id and s.status in ('booked', 'in_stay');

  perform audit.log('guest'::public.actor_type, 'hotels', 'stay.cancelled',
    p_target_type => 'stay', p_target_id => p_stay_id,
    p_after => jsonb_build_object('by', 'guest', 'reason', nullif(btrim(coalesce(p_reason, '')), ''),
                                  'refund_due', true, 'refund_kes', v_stay.refund_amount_kes, 'fee_kes', 0,
                                  'full_refund', true));

  return jsonb_build_object('ok', true, 'status', v_stay.status,
                            'refund_kes', v_stay.refund_amount_kes, 'refund_due_at', v_stay.refund_due_at);
end;
$$;

revoke all on function public.fn_stay_guest_can_cancel(public.stay, integer) from public, anon, authenticated;
revoke all on function public.rpc_stay_guest_cancel_quote(uuid) from public, anon;
revoke all on function public.rpc_stay_guest_cancel(uuid, text) from public, anon;
grant execute on function public.rpc_stay_guest_cancel_quote(uuid) to authenticated;
grant execute on function public.rpc_stay_guest_cancel(uuid, text) to authenticated;
