-- =====================================================================
-- FestPass · Squad 24 · Lab 3 · 04_concurrency_demo.sql
-- Race condition "two buyers, one last ticket" and gapless legal numbering,
-- both solved with InnoDB row locks (SELECT ... FOR UPDATE).
--
-- Run after 01 + 02. The seed leaves EXACTLY ONE ticket in the tier
-- 'Last Chance' of 'Aegean Waves' (quota 3, sold 2).
--
-- HOW TO DEMO IN MYSQL WORKBENCH (two connections = two buyers):
--   1. Open TWO SQL tabs on two separate connections (Workbench: open the
--      same connection twice from the home screen, or File > New Query Tab
--      on two different connections). Make sure auto-commit is ON in both
--      (the toolbar button); START TRANSACTION overrides it anyway.
--   2. Run PART 0 once in either tab to reset the demo.
--   3. Run PART A step by step: Tab 1 = buyer Elif, Tab 2 = buyer Can.
--   4. Run PART B (stored procedure, same idea, fully automatic).
--   5. Run PART C for the gapless invoice numbering.
-- The automated version (real threads, 20 parallel buyers) is
-- api/tests/test_concurrency.py and prints the same outcome.
-- =====================================================================
USE festpass;

-- ---------------------------------------------------------------------
-- PART 0  Reset: remove any demo orders of the 'Last Chance' tier beyond
--         the two seeded ones, then show the stock (expected: remaining = 1)
-- ---------------------------------------------------------------------
SET @tier = (SELECT t.tier_id FROM TicketTiers t JOIN Festivals f ON f.festival_id = t.festival_id
              WHERE f.name = 'Aegean Waves' AND t.tier_name = 'Last Chance');
SET @elif = (SELECT user_id FROM Users WHERE email = 'elif@festpass.com');
SET @can  = (SELECT user_id FROM Users WHERE email = 'can@festpass.com');
-- Demo orders are unpaid PENDING holds, so cancelling them frees the ticket again.
UPDATE Tickets tk JOIN Orders o ON o.order_id = tk.order_id
   SET tk.status = 'VOID'
 WHERE tk.tier_id = @tier AND o.status = 'PENDING' AND tk.status = 'VALID';
UPDATE Orders o SET o.status = 'CANCELLED'
 WHERE o.status = 'PENDING' AND EXISTS (SELECT 1 FROM Tickets tk WHERE tk.order_id = o.order_id AND tk.tier_id = @tier);
SELECT tier_name, quota, sold, remaining FROM v_tier_availability WHERE tier_id = @tier;

-- ---------------------------------------------------------------------
-- WHAT GOES WRONG WITHOUT A LOCK (do not run; explanation only)
--   t1  Tab 1: SELECT COUNT(*) ... -> 2 sold, 1 left
--   t2  Tab 2: SELECT COUNT(*) ... -> 2 sold, 1 left   (plain reads do not block)
--   t3  Tab 1: INSERT ticket; COMMIT                   -> 3 sold
--   t4  Tab 2: INSERT ticket; COMMIT                   -> 4 sold = OVERSOLD (quota 3)
-- Under REPEATABLE READ both plain SELECTs read the same snapshot, so both
-- "see" one ticket left. The check-then-insert is not atomic.
-- ---------------------------------------------------------------------

-- ---------------------------------------------------------------------
-- PART A  The fix, by hand. Run the lines in the order of the step numbers.
-- ---------------------------------------------------------------------
-- [Tab 1 · step 1] buyer Elif starts and LOCKS the tier row
SET @tier = (SELECT t.tier_id FROM TicketTiers t JOIN Festivals f ON f.festival_id = t.festival_id
              WHERE f.name = 'Aegean Waves' AND t.tier_name = 'Last Chance');
SET @buyer = (SELECT user_id FROM Users WHERE email = 'elif@festpass.com');
START TRANSACTION;
SELECT tier_id, quota FROM TicketTiers WHERE tier_id = @tier FOR UPDATE;      -- X-lock acquired
SELECT COUNT(*) AS sold FROM Tickets WHERE tier_id = @tier AND status IN ('VALID','CHECKED_IN');  -- 2 -> 1 left

-- [Tab 2 · step 2] buyer Can tries the same thing at the same moment
SET @tier = (SELECT t.tier_id FROM TicketTiers t JOIN Festivals f ON f.festival_id = t.festival_id
              WHERE f.name = 'Aegean Waves' AND t.tier_name = 'Last Chance');
SET @buyer = (SELECT user_id FROM Users WHERE email = 'can@festpass.com');
START TRANSACTION;
SELECT tier_id, quota FROM TicketTiers WHERE tier_id = @tier FOR UPDATE;      -- BLOCKS here (spinner) until Tab 1 ends

-- [Tab 1 · step 3] Elif creates the hold and the ticket, then commits
INSERT INTO Orders (buyer_id, festival_id, status, created_at, expires_at)
SELECT @buyer, festival_id, 'PENDING', NOW(), NOW() + INTERVAL 10 MINUTE FROM TicketTiers WHERE tier_id = @tier;
INSERT INTO Tickets (order_id, tier_id, holder_id, qr_token)
VALUES (LAST_INSERT_ID(), @tier, @buyer, SHA2(CONCAT(UUID(), RAND()), 256));
COMMIT;                                                                       -- lock released

-- [Tab 2 · step 4] Can's SELECT ... FOR UPDATE now returns. He MUST re-count
-- while holding the lock: the locking read sees the committed ticket.
SELECT COUNT(*) AS sold FROM Tickets WHERE tier_id = @tier AND status IN ('VALID','CHECKED_IN');  -- 3 = quota
-- 3 >= quota 3, so the application rolls back and shows "Sold out":
ROLLBACK;

-- [any tab · step 5] proof: never more than the quota
SELECT tier_name, quota, sold, remaining FROM v_tier_availability WHERE tier_id = @tier;  -- sold 3, remaining 0

-- Why the re-count in step 4 sees the new row: after waiting for the lock,
-- InnoDB returns the latest committed version for locking reads, and the
-- COUNT runs after the lock was granted, so it reads the committed insert.
-- (In the stored procedure below the COUNT happens after FOR UPDATE too.)

-- ---------------------------------------------------------------------
-- PART B  Same protection packaged as a stored procedure (01_schema_ddl.sql).
--         Run PART 0 first to free the ticket again, then in BOTH tabs
--         (as fast as you can, or with the Python test for real parallelism):
-- ---------------------------------------------------------------------
-- [Tab 1]
CALL sp_purchase_tickets((SELECT user_id FROM Users WHERE email = 'elif@festpass.com'),
                         (SELECT t.tier_id FROM TicketTiers t WHERE t.tier_name = 'Last Chance'), 1, @order_id, @msg);
SELECT @order_id AS order_id, @msg AS result;                 -- OK
-- [Tab 2]
CALL sp_purchase_tickets((SELECT user_id FROM Users WHERE email = 'can@festpass.com'),
                         (SELECT t.tier_id FROM TicketTiers t WHERE t.tier_name = 'Last Chance'), 1, @order_id, @msg);
SELECT @order_id AS order_id, @msg AS result;                 -- NULL, 'SOLD_OUT (rule 2)'

-- ---------------------------------------------------------------------
-- PART C  Gapless legal document numbering (KVKK / VUK requirement)
--   * DocumentSequences holds ONE counter row per (series, year).
--   * sp_issue_document locks that row with SELECT ... FOR UPDATE, adds 1
--     and inserts the Invoices row in the SAME transaction as the payment.
--   * Concurrent payments queue on the counter row, so two transactions can
--     never draw the same number (UNIQUE(series, year, sequence_no) is the
--     safety net).
--   * If the payment transaction fails, ROLLBACK also undoes the +1, so the
--     number is NOT consumed: no gap. AUTO_INCREMENT cannot do this: InnoDB
--     never returns auto-increment values after a rollback.
--   * A wrong document is never deleted or renumbered: it is CANCELLED and
--     keeps its number; the correction gets the next number.
-- ---------------------------------------------------------------------
SELECT * FROM v_invoice_gap_audit;                                -- gaps = 0

-- C1 A failed payment transaction does not burn a number
SET @before = (SELECT last_number FROM DocumentSequences WHERE series_code = 'FPI' AND fiscal_year = YEAR(NOW()));
START TRANSACTION;
INSERT INTO Payments (order_id, payment_type, amount, method, status, provider_ref)
SELECT order_id, 'CHARGE', 500.00, 'CARD', 'CAPTURED', CONCAT('DEMO-ROLLBACK-', UUID_SHORT())
  FROM Orders ORDER BY order_id DESC LIMIT 1;
CALL sp_issue_document(LAST_INSERT_ID(), NOW(), @doc);
SELECT @doc AS number_drawn_inside_tx;                           -- e.g. FPI-2026-000299
ROLLBACK;                                                        -- card capture "failed" later
SELECT @before AS before_tx,
       (SELECT last_number FROM DocumentSequences WHERE series_code = 'FPI' AND fiscal_year = YEAR(NOW())) AS after_rollback;  -- equal

-- C2 Cancelling a document keeps its number (no reuse, no delete)
SET @inv = (SELECT MAX(invoice_id) FROM Invoices WHERE series_code = 'FPI');
UPDATE Invoices SET status = 'CANCELLED', cancel_reason = 'Demo: issued with wrong buyer details'
 WHERE invoice_id = @inv AND status = 'ISSUED';
SELECT document_no, status, cancelled_at, cancel_reason FROM v_invoice_register WHERE invoice_id = @inv;
-- These two statements are rejected by triggers (run them to show the error):
-- DELETE FROM Invoices WHERE invoice_id = @inv;                         -- Error 1644: never deleted
-- UPDATE Invoices SET sequence_no = sequence_no + 1 WHERE invoice_id = @inv;  -- Error 1644: number immutable
SELECT * FROM v_invoice_gap_audit;                                -- still gaps = 0
