-- The Aureus ledger feed passes the wiring check (owner, 30 Nov 2026: "Yes,
-- fix it here").
--
-- public.rpc_aureus_ledger_feed (20270348000100) is called by the Aureus
-- server with the project's public key, so anon may execute it on purpose,
-- and each call marks the postings Aureus confirmed as received. The wiring
-- check (fn_wiring_check) flagged both as critical, which failed CI on main:
--   * anon_execute: anon may execute a security definer function that writes;
--   * audit_log: it changes state without calling audit.log.
-- Both are by design, so they are recorded with their reasons, as for the
-- M-Pesa and bank callbacks. Nothing about the function changes.
--
-- Rollback:
--   delete from public.wiring_anon_allow where function_name = 'rpc_aureus_ledger_feed';
--   delete from public.wiring_audit_exempt where function_name = 'rpc_aureus_ledger_feed';

insert into public.wiring_anon_allow (function_name, reason, guarded_by) values
  ('rpc_aureus_ledger_feed',
   'The Aureus server reads the Finance ledger feed with the project''s public key and no application session, so it never holds the service-role key.',
   'Refuses any call whose 64-character proof does not hash (SHA-256) to the Vault secret aureus_ledger_feed_key_sha256, compared in constant time, before any read or write; limits and received ids are capped at 100.')
on conflict (function_name) do nothing;

insert into public.wiring_audit_exempt (function_name, reason, recorded_in) values
  ('rpc_aureus_ledger_feed',
   'Delivery bookkeeping only: each poll marks the postings Aureus confirmed. The postings themselves are already ledger transactions; auditing every poll would be volume without accountability.',
   'ledger.aureus_delivery.received_at, one row per ledger transaction')
on conflict (function_name) do nothing;
