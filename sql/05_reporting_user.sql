-- =====================================================================
-- FestPass · Squad 24 · Lab 3 · 05_reporting_user.sql   (optional, run as root after 01)
-- KVKK data minimisation at the account level (AI-audit finding C9):
-- masking views only protect data if report users cannot read the base
-- tables. This account can read ONLY the masked / aggregate views.
-- The views are SQL SECURITY DEFINER, so they still read the base tables.
-- Change the password before using it anywhere but a local demo.
-- =====================================================================
CREATE USER IF NOT EXISTS 'festpass_report'@'%' IDENTIFIED BY 'change-me-report';
GRANT SELECT ON festpass.v_users_masked      TO 'festpass_report'@'%';
GRANT SELECT ON festpass.v_payments_masked   TO 'festpass_report'@'%';
GRANT SELECT ON festpass.v_vendors_masked    TO 'festpass_report'@'%';
GRANT SELECT ON festpass.v_festival_stats    TO 'festpass_report'@'%';
GRANT SELECT ON festpass.v_daily_revenue     TO 'festpass_report'@'%';
GRANT SELECT ON festpass.v_tier_availability TO 'festpass_report'@'%';
GRANT SELECT ON festpass.v_invoice_register  TO 'festpass_report'@'%';
GRANT SELECT ON festpass.v_invoice_gap_audit TO 'festpass_report'@'%';
FLUSH PRIVILEGES;

-- Check (log in as festpass_report):
--   SELECT * FROM festpass.v_users_masked LIMIT 3;   -- works, data masked
--   SELECT email FROM festpass.Users LIMIT 1;        -- ERROR 1142: SELECT command denied
