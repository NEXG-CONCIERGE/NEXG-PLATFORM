-- Registers merchant.description_changed, which rpc_merchant_set_short_description
-- (20270372000100) logs. Without this row every use raised an
-- audit.unknown_action alert and test 80 failed on main.

insert into audit.action_registry (action, module, default_severity, description) values
  ('merchant.description_changed', 'merchants', 'info', 'Merchant changed its store''s short description')
on conflict (action) do nothing;
