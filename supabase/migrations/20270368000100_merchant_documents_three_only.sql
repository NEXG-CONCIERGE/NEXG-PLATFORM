-- Merchant documents: only three, for every category (owner, 1 Dec 2026:
-- "only have Business permit, KRA Pin and CR12").
--
--   * Business permit (county): required and needed to go live (as before).
--   * KRA PIN certificate and business registration certificate (CR12):
--     asked for, optional (essential = false), as before.
--   * Every other merchant document kind (intake and handover process, menu,
--     warranty terms, TRA licence, food handler certificate, liquor licence,
--     VMD licence, ...) is no longer asked for: required = false.
--
-- fn_merchant_required_docs filters on required, and everything that asks a
-- merchant for paperwork reads it (merchant dashboard, onboarding documents
-- step, fn_merchant_go_live_missing, readiness, console review), so the
-- dropped kinds disappear from every list and stop blocking go-live.
-- Uploaded copies stay on file; nothing is deleted.
--
-- The liquor licence goes too (owner, 1 Dec 2026: "Drop it too").
-- fn_merchant_liquor_licensed still needs a verified liquor licence to sell
-- age-restricted items: merchants with one on file keep selling them; new
-- ones can no longer upload one.
--
-- Rollback: restore required / essential from 20270126000200,
-- 20270110410100 and 20270223100200.

update public.document_requirement
set required = true, essential = true
where owner_type = 'merchant' and kind = 'business_permit';

update public.document_requirement
set required = true, essential = false
where owner_type = 'merchant' and kind in ('kra_pin', 'business_registration_cert');

update public.document_requirement
set required = false, essential = false
where owner_type = 'merchant'
  and kind not in ('business_permit', 'kra_pin', 'business_registration_cert');

do $$
begin
  if (select count(*) from public.document_requirement
      where owner_type = 'merchant' and required) <> 3 then
    raise exception 'Expected exactly three merchant document kinds to be asked for.';
  end if;
end $$;
