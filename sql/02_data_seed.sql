-- =====================================================================
-- FestPass · Squad 24 · Lab 3 · 02_data_seed.sql
-- Coherent demo data for every table. Run AFTER 01_schema_ddl.sql.
--
--   * Deterministic: no RAND() decides who buys what, so every run gives the
--     same row counts and the same analytics results (dates are relative to
--     the day you import, so festivals stay "upcoming" / "live" / "finished").
--   * Every row passes the CHECK constraints, foreign keys and triggers of
--     01_schema_ddl.sql: rows are inserted in the same order the business
--     would create them (festival DRAFT -> tiers -> ON_SALE -> orders -> ...).
--   * Every demo account's password is  Password123!  (bcrypt hash below).
-- Expected volume: 5 roles, 51 users, 7 venues, 7 festivals, 14 tiers,
-- ~290 orders, ~570 tickets, ~300 payments, ~300 invoices, 8 vendors,
-- 24 stalls, 11 allocations, ~190 gate scans, 1 transfer.
-- =====================================================================
USE festpass;

SET @pw = '$2a$10$kSWEXFwL3zMeAgG69jcnNObHw7Cq003Winb7sPUtfjsBKG.rYjJje';
SET @r_att  = (SELECT role_id FROM Roles WHERE role_name = 'ATTENDEE');
SET @r_org  = (SELECT role_id FROM Roles WHERE role_name = 'ORGANIZER');
SET @r_vm   = (SELECT role_id FROM Roles WHERE role_name = 'VENDOR_MANAGER');
SET @r_gate = (SELECT role_id FROM Roles WHERE role_name = 'GATE_STAFF');
SET @r_aud  = (SELECT role_id FROM Roles WHERE role_name = 'AUDITOR');

-- ---------------------------------------------------------------- Users
INSERT INTO Users (role_id, email, password_hash, full_name, phone, date_of_birth) VALUES
 (@r_org,  'organizer@festpass.com',  @pw, 'Selin Arslan',   '+905301110001', '1988-04-12'),
 (@r_org,  'organizer2@festpass.com', @pw, 'Kerem Yildiz',   '+905301110002', '1985-09-30'),
 (@r_gate, 'gate@festpass.com',       @pw, 'Burak Demir',    '+905301110003', '1999-01-20'),
 (@r_gate, 'gate2@festpass.com',      @pw, 'Zeynep Kaya',    '+905301110004', '2000-06-05'),
 (@r_aud,  'auditor@festpass.com',    @pw, 'Hakan Celik',    '+905301110005', '1979-11-11'),
 (@r_vm,   'vendor@festpass.com',     @pw, 'Murat Ozturk',   '+905301110006', '1983-02-17'),
 (@r_vm,   'vendor2@festpass.com',    @pw, 'Ece Sahin',      '+905301110007', '1991-07-08'),
 (@r_att,  'ayse@festpass.com',       @pw, 'Ayse Korkmaz',   '+905301110008', '2001-03-14'),
 (@r_att,  'can@festpass.com',        @pw, 'Can Aydin',      '+905301110009', '1998-12-01'),
 (@r_att,  'elif@festpass.com',       @pw, 'Elif Polat',     '+905301110010', '2003-08-22'),
 (@r_att,  'deniz@festpass.com',      @pw, 'Deniz Kurt (minor)', '+905301110011', CURDATE() - INTERVAL 15 YEAR);

SET @org  = (SELECT user_id FROM Users WHERE email = 'organizer@festpass.com');
SET @org2 = (SELECT user_id FROM Users WHERE email = 'organizer2@festpass.com');
SET @gate = (SELECT user_id FROM Users WHERE email = 'gate@festpass.com');
SET @gate2= (SELECT user_id FROM Users WHERE email = 'gate2@festpass.com');
SET @vm1  = (SELECT user_id FROM Users WHERE email = 'vendor@festpass.com');
SET @vm2  = (SELECT user_id FROM Users WHERE email = 'vendor2@festpass.com');
SET @ayse = (SELECT user_id FROM Users WHERE email = 'ayse@festpass.com');
SET @can  = (SELECT user_id FROM Users WHERE email = 'can@festpass.com');
SET @elif = (SELECT user_id FROM Users WHERE email = 'elif@festpass.com');

-- 40 extra attendees (fan1..fan40@example.com) so analytics have volume.
DELIMITER $$
CREATE PROCEDURE seed_attendees()
BEGIN
  DECLARE i INT DEFAULT 1;
  WHILE i <= 40 DO
    INSERT INTO Users (role_id, email, password_hash, full_name, date_of_birth)
    VALUES (@r_att, CONCAT('fan', i, '@example.com'), @pw,
            CONCAT(ELT(1 + (i MOD 10), 'Mert','Selin','Emre','Irem','Ozan','Melis','Kaan','Derya','Baris','Yasemin'), ' ',
                   ELT(1 + ((i DIV 10 + i * 3) MOD 10), 'Acar','Bulut','Cetin','Dogan','Erdem','Firat','Gunes','Isik','Koc','Ucar')),
            DATE('1988-01-01') + INTERVAL (i * 97) DAY);
    SET i = i + 1;
  END WHILE;
END$$
DELIMITER ;
CALL seed_attendees();
DROP PROCEDURE seed_attendees;

-- --------------------------------------------------------------- Venues
INSERT INTO Venues (venue_name, city) VALUES
 ('KucukCiftlik Park',     'Istanbul'),
 ('Maslak Festival Area',  'Istanbul'),
 ('Alsancak Kordon',       'Izmir'),
 ('Konyaalti Beach Stage', 'Antalya'),
 ('Goreme Open Air',       'Nevsehir'),
 ('ODTU Stadium',          'Ankara'),
 ('Bursa Kultur Park',     'Bursa');   -- no festival yet: free to delete in the CRUD demo

SET @vn1 = (SELECT venue_id FROM Venues WHERE venue_name = 'KucukCiftlik Park');
SET @vn2 = (SELECT venue_id FROM Venues WHERE venue_name = 'Maslak Festival Area');
SET @vn3 = (SELECT venue_id FROM Venues WHERE venue_name = 'Alsancak Kordon');
SET @vn4 = (SELECT venue_id FROM Venues WHERE venue_name = 'Konyaalti Beach Stage');
SET @vn5 = (SELECT venue_id FROM Venues WHERE venue_name = 'Goreme Open Air');
SET @vn6 = (SELECT venue_id FROM Venues WHERE venue_name = 'ODTU Stadium');

-- ------------------------------------------------------------ Festivals
-- Ankara Rock Nights 2025 and 2026 share a venue: the reason Venues exists.
INSERT INTO Festivals (organizer_id, venue_id, name, start_date, end_date, daily_capacity, min_age) VALUES
 (@org,  @vn1, 'Istanbul Sound Festival', CURDATE() + INTERVAL 45 DAY, CURDATE() + INTERVAL 47 DAY, 6000, 16),
 (@org,  @vn2, 'Bosphorus Beats',         CURDATE() - INTERVAL 1 DAY,  CURDATE() + INTERVAL 1 DAY,  3000, 18),
 (@org,  @vn3, 'Aegean Waves',            CURDATE() + INTERVAL 15 DAY, CURDATE() + INTERVAL 16 DAY, 2500, 16),
 (@org,  @vn4, 'Antalya Sunset Sessions', CURDATE() + INTERVAL 5 DAY,  CURDATE() + INTERVAL 6 DAY,  1500, 18),
 (@org2, @vn5, 'Cappadocia Echoes',       CURDATE() + INTERVAL 90 DAY, CURDATE() + INTERVAL 92 DAY, 4000, 16),
 (@org,  @vn6, 'Ankara Rock Nights',      CURDATE() - INTERVAL 40 DAY, CURDATE() - INTERVAL 38 DAY, 2000, 16),
 (@org2, @vn6, 'Ankara Rock Nights',      CURDATE() + INTERVAL 325 DAY, CURDATE() + INTERVAL 327 DAY, 2200, 16);

SET @f1 = (SELECT festival_id FROM Festivals WHERE name = 'Istanbul Sound Festival');
SET @f2 = (SELECT festival_id FROM Festivals WHERE name = 'Bosphorus Beats');
SET @f3 = (SELECT festival_id FROM Festivals WHERE name = 'Aegean Waves');
SET @f4 = (SELECT festival_id FROM Festivals WHERE name = 'Antalya Sunset Sessions');
SET @f5 = (SELECT festival_id FROM Festivals WHERE name = 'Cappadocia Echoes');
SET @f6 = (SELECT festival_id FROM Festivals WHERE name = 'Ankara Rock Nights' AND start_date < CURDATE());
SET @f7 = (SELECT festival_id FROM Festivals WHERE name = 'Ankara Rock Nights' AND start_date > CURDATE());

-- --------------------------------------------------------- Ticket tiers
INSERT INTO TicketTiers (festival_id, tier_name, price, quota, max_per_order, sale_start, sale_end) VALUES
 (@f1, 'Early Bird',   1250.00, 1000, 6, NOW() - INTERVAL 30 DAY, NOW() + INTERVAL 40 DAY),
 (@f1, 'General',      1850.00, 4000, 6, NOW() - INTERVAL 30 DAY, NOW() + INTERVAL 44 DAY),
 (@f1, 'VIP',          4500.00,  500, 4, NOW() - INTERVAL 30 DAY, NOW() + INTERVAL 44 DAY),
 (@f2, 'General',      1500.00, 2600, 6, NOW() - INTERVAL 60 DAY, NOW() + INTERVAL 1 DAY),
 (@f2, 'VIP',          3600.00,  400, 4, NOW() - INTERVAL 60 DAY, NOW() + INTERVAL 1 DAY),
 (@f3, 'General',       950.00, 2000, 6, NOW() - INTERVAL 20 DAY, NOW() + INTERVAL 14 DAY),
 (@f3, 'Backstage',    2750.00,  100, 2, NOW() - INTERVAL 20 DAY, NOW() + INTERVAL 14 DAY),
 (@f4, 'Sunset Pass',  1100.00, 1500, 6, NOW() - INTERVAL 20 DAY, NOW() + INTERVAL 4 DAY),
 (@f5, 'Early Bird',   1400.00, 1000, 6, NOW() + INTERVAL 7 DAY,  NOW() + INTERVAL 60 DAY),
 (@f5, 'General',      2100.00, 3000, 6, NOW() + INTERVAL 7 DAY,  NOW() + INTERVAL 89 DAY),
 (@f6, 'General',       900.00, 1800, 6, NOW() - INTERVAL 90 DAY, NOW() - INTERVAL 40 DAY),
 (@f6, 'VIP',          2200.00,  200, 4, NOW() - INTERVAL 90 DAY, NOW() - INTERVAL 40 DAY),
 (@f7, 'General',      1000.00, 2000, 6, NOW() + INTERVAL 30 DAY, NOW() + INTERVAL 320 DAY),
 -- Concurrency demo tier: exactly 1 ticket left after the seed (see 04_concurrency_demo.sql)
 (@f3, 'Last Chance',   500.00,    3, 1, NOW() - INTERVAL 20 DAY, NOW() + INTERVAL 14 DAY);

-- Open sales (Rule 12: DRAFT -> ON_SALE). Cappadocia and Ankara 2027 stay DRAFT.
UPDATE Festivals SET status = 'ON_SALE' WHERE festival_id IN (@f1, @f2, @f3, @f4, @f6);

-- ---------------------------------------------------- Orders & payments
-- Deterministic generator: buyer, tier, quantity, date and payment method are
-- derived from the loop counter, so results are reproducible. Each paid order
-- gets exactly one CAPTURED CHARGE equal to SUM(price) of its tickets.
DELIMITER $$
CREATE PROCEDURE seed_orders(IN p_fest BIGINT UNSIGNED, IN p_orders INT, IN p_first_day INT, IN p_days_back INT)
BEGIN
  DECLARE i INT DEFAULT 0;
  DECLARE v_buyer BIGINT UNSIGNED;
  DECLARE v_tier BIGINT UNSIGNED;
  DECLARE v_tiers INT;
  DECLARE v_pick INT;
  DECLARE v_qty INT;
  DECLARE v_created DATETIME;
  DECLARE v_order BIGINT UNSIGNED;
  DECLARE v_total DECIMAL(10,2);
  DECLARE v_method VARCHAR(20);
  DECLARE k INT;
  SELECT COUNT(*) INTO v_tiers FROM TicketTiers WHERE festival_id = p_fest AND tier_name <> 'Last Chance';
  WHILE i < p_orders DO
    SET v_buyer = (SELECT user_id FROM Users WHERE email = CONCAT('fan', 1 + ((i * 7 + p_fest * 3) MOD 40), '@example.com'));
    -- weighted tier choice: the cheapest tiers sell most (pick 0 three times out of five)
    SET v_pick = IF((i MOD 5) < 3, 0, (i MOD v_tiers));
    SELECT tier_id INTO v_tier FROM TicketTiers
     WHERE festival_id = p_fest AND tier_name <> 'Last Chance' ORDER BY price, tier_id LIMIT v_pick, 1;
    SET v_qty = 1 + (i MOD 3);
    SET v_created = NOW() - INTERVAL (p_first_day + ((i * 13) MOD p_days_back)) DAY - INTERVAL ((i * 37) MOD 600) MINUTE;
    SET v_method = ELT(1 + (i MOD 3), 'CARD', 'BANK_TRANSFER', 'WALLET');
    IF (SELECT COUNT(*) FROM Tickets tk JOIN Orders o ON o.order_id = tk.order_id
         WHERE o.buyer_id = v_buyer AND o.festival_id = p_fest
           AND o.status IN ('PENDING','PAID') AND tk.status IN ('VALID','CHECKED_IN')) + v_qty <= 10 THEN
      INSERT INTO Orders (buyer_id, festival_id, status, created_at, expires_at, paid_at)
      VALUES (v_buyer, p_fest, 'PAID', v_created, v_created + INTERVAL 10 MINUTE, v_created + INTERVAL 2 MINUTE);
      SET v_order = LAST_INSERT_ID();
      SET k = 0;
      WHILE k < v_qty DO
        INSERT INTO Tickets (order_id, tier_id, holder_id, qr_token, issued_at)
        VALUES (v_order, v_tier, v_buyer, SHA2(CONCAT('seed', v_order, '-', k, '-', UUID()), 256), v_created);
        SET k = k + 1;
      END WHILE;
      SELECT SUM(t.price) INTO v_total FROM Tickets tk JOIN TicketTiers t ON t.tier_id = tk.tier_id WHERE tk.order_id = v_order;
      INSERT INTO Payments (order_id, payment_type, amount, method, card_last4, status, provider_ref, processed_at)
      VALUES (v_order, 'CHARGE', v_total, v_method,
              IF(v_method = 'CARD', LPAD((i * 1337 + p_fest * 71) MOD 10000, 4, '0'), NULL),
              'CAPTURED', CONCAT('SEED-', LPAD(v_order, 6, '0')), v_created + INTERVAL 2 MINUTE);
    END IF;
    SET i = i + 1;
  END WHILE;
END$$
DELIMITER ;

-- (festival, orders, sales started N days ago at the latest, spread over M days)
CALL seed_orders(@f1, 90, 1, 28);
CALL seed_orders(@f2, 70, 2, 50);
CALL seed_orders(@f3, 40, 1, 18);
CALL seed_orders(@f4, 25, 1, 18);
CALL seed_orders(@f6, 60, 41, 48);   -- finished festival: every sale happened before it started
DROP PROCEDURE seed_orders;

-- Abandoned checkout: hold expired without payment (Rule 3) -> EXPIRED + VOID
SET @tierF1EB = (SELECT tier_id FROM TicketTiers WHERE festival_id = @f1 AND tier_name = 'Early Bird');
INSERT INTO Orders (buyer_id, festival_id, status, created_at, expires_at)
VALUES ((SELECT user_id FROM Users WHERE email = 'fan5@example.com'), @f1, 'PENDING', NOW() - INTERVAL 2 HOUR, NOW() - INTERVAL 110 MINUTE);
SET @oExp = LAST_INSERT_ID();
INSERT INTO Tickets (order_id, tier_id, holder_id, qr_token, issued_at)
VALUES (@oExp, @tierF1EB, (SELECT user_id FROM Users WHERE email = 'fan5@example.com'), SHA2(CONCAT('expired', UUID()), 256), NOW() - INTERVAL 2 HOUR);
UPDATE Tickets SET status = 'VOID' WHERE order_id = @oExp;
UPDATE Orders SET status = 'EXPIRED' WHERE order_id = @oExp;

-- "Last Chance" tier: 2 of 3 sold, leaving exactly ONE ticket for the race demo
SET @tierLast = (SELECT tier_id FROM TicketTiers WHERE festival_id = @f3 AND tier_name = 'Last Chance');
INSERT INTO Orders (buyer_id, festival_id, status, created_at, expires_at, paid_at)
VALUES ((SELECT user_id FROM Users WHERE email = 'fan11@example.com'), @f3, 'PAID', NOW() - INTERVAL 3 DAY,
        NOW() - INTERVAL 3 DAY + INTERVAL 10 MINUTE, NOW() - INTERVAL 3 DAY + INTERVAL 1 MINUTE);
SET @oL1 = LAST_INSERT_ID();
INSERT INTO Tickets (order_id, tier_id, holder_id, qr_token, issued_at)
VALUES (@oL1, @tierLast, (SELECT user_id FROM Users WHERE email = 'fan11@example.com'), SHA2(CONCAT('last1', UUID()), 256), NOW() - INTERVAL 3 DAY);
INSERT INTO Payments (order_id, payment_type, amount, method, card_last4, status, provider_ref, processed_at)
VALUES (@oL1, 'CHARGE', 500.00, 'CARD', '4242', 'CAPTURED', 'DEMO-LAST-0001', NOW() - INTERVAL 3 DAY + INTERVAL 1 MINUTE);
INSERT INTO Orders (buyer_id, festival_id, status, created_at, expires_at, paid_at)
VALUES ((SELECT user_id FROM Users WHERE email = 'fan12@example.com'), @f3, 'PAID', NOW() - INTERVAL 2 DAY,
        NOW() - INTERVAL 2 DAY + INTERVAL 10 MINUTE, NOW() - INTERVAL 2 DAY + INTERVAL 1 MINUTE);
SET @oL2 = LAST_INSERT_ID();
INSERT INTO Tickets (order_id, tier_id, holder_id, qr_token, issued_at)
VALUES (@oL2, @tierLast, (SELECT user_id FROM Users WHERE email = 'fan12@example.com'), SHA2(CONCAT('last2', UUID()), 256), NOW() - INTERVAL 2 DAY);
INSERT INTO Payments (order_id, payment_type, amount, method, status, provider_ref, processed_at)
VALUES (@oL2, 'CHARGE', 500.00, 'WALLET', 'CAPTURED', 'DEMO-LAST-0002', NOW() - INTERVAL 2 DAY + INTERVAL 1 MINUTE);

-- Named demo orders for the demo attendees -----------------------------
-- Ayse: 2 x General for Istanbul Sound Festival (one for herself, one named for Elif)
SET @tierF1Gen = (SELECT tier_id FROM TicketTiers WHERE festival_id = @f1 AND tier_name = 'General');
SET @tierF1Vip = (SELECT tier_id FROM TicketTiers WHERE festival_id = @f1 AND tier_name = 'VIP');
INSERT INTO Orders (buyer_id, festival_id, status, created_at, expires_at, paid_at)
VALUES (@ayse, @f1, 'PAID', NOW() - INTERVAL 3 DAY, NOW() - INTERVAL 3 DAY + INTERVAL 10 MINUTE, NOW() - INTERVAL 3 DAY + INTERVAL 1 MINUTE);
SET @o1 = LAST_INSERT_ID();
INSERT INTO Tickets (order_id, tier_id, holder_id, qr_token, issued_at) VALUES
 (@o1, @tierF1Gen, @ayse, SHA2(CONCAT('ayse1', UUID()), 256), NOW() - INTERVAL 3 DAY),
 (@o1, @tierF1Gen, @elif, SHA2(CONCAT('ayse2', UUID()), 256), NOW() - INTERVAL 3 DAY);
INSERT INTO Payments (order_id, payment_type, amount, method, card_last4, status, provider_ref, processed_at)
VALUES (@o1, 'CHARGE', 3700.00, 'CARD', '1881', 'CAPTURED', 'DEMO-AYSE-F1-0001', NOW() - INTERVAL 3 DAY + INTERVAL 1 MINUTE);

-- Ayse: 1 x VIP, refunded at 90 % because the request was >= 30 days before start (Rule 6)
INSERT INTO Orders (buyer_id, festival_id, status, created_at, expires_at, paid_at)
VALUES (@ayse, @f1, 'PAID', NOW() - INTERVAL 6 DAY, NOW() - INTERVAL 6 DAY + INTERVAL 10 MINUTE, NOW() - INTERVAL 6 DAY + INTERVAL 1 MINUTE);
SET @o2 = LAST_INSERT_ID();
INSERT INTO Tickets (order_id, tier_id, holder_id, qr_token, issued_at)
VALUES (@o2, @tierF1Vip, @ayse, SHA2(CONCAT('ayse3', UUID()), 256), NOW() - INTERVAL 6 DAY);
INSERT INTO Payments (order_id, payment_type, amount, method, status, provider_ref, processed_at)
VALUES (@o2, 'CHARGE', 4500.00, 'WALLET', 'CAPTURED', 'DEMO-AYSE-F1-0002', NOW() - INTERVAL 6 DAY + INTERVAL 1 MINUTE);
INSERT INTO Payments (order_id, payment_type, amount, method, status, provider_ref, processed_at)
VALUES (@o2, 'REFUND', 4050.00, 'WALLET', 'CAPTURED', 'DEMO-AYSE-F1-0002-R1', NOW() - INTERVAL 2 DAY);
UPDATE Tickets SET status = 'REFUNDED' WHERE order_id = @o2;
UPDATE Orders SET status = 'REFUNDED' WHERE order_id = @o2;

-- Can: 2 x General for Aegean Waves; Can then transferred one to Ayse (Rule 5)
SET @tierF3Gen = (SELECT tier_id FROM TicketTiers WHERE festival_id = @f3 AND tier_name = 'General');
INSERT INTO Orders (buyer_id, festival_id, status, created_at, expires_at, paid_at)
VALUES (@can, @f3, 'PAID', NOW() - INTERVAL 5 DAY, NOW() - INTERVAL 5 DAY + INTERVAL 10 MINUTE, NOW() - INTERVAL 5 DAY + INTERVAL 1 MINUTE);
SET @o3 = LAST_INSERT_ID();
INSERT INTO Tickets (order_id, tier_id, holder_id, qr_token, issued_at) VALUES
 (@o3, @tierF3Gen, @can, SHA2(CONCAT('can1', UUID()), 256), NOW() - INTERVAL 5 DAY),
 (@o3, @tierF3Gen, @can, SHA2(CONCAT('can2', UUID()), 256), NOW() - INTERVAL 5 DAY);
INSERT INTO Payments (order_id, payment_type, amount, method, card_last4, status, provider_ref, processed_at)
VALUES (@o3, 'CHARGE', 1900.00, 'CARD', '5100', 'CAPTURED', 'DEMO-CAN-F3-0001', NOW() - INTERVAL 5 DAY + INTERVAL 1 MINUTE);
SET @tx = (SELECT ticket_id FROM Tickets WHERE order_id = @o3 ORDER BY ticket_id LIMIT 1);
INSERT INTO TicketTransfers (ticket_id, from_user_id, to_user_id, transferred_at) VALUES (@tx, @can, @ayse, NOW() - INTERVAL 1 DAY);
UPDATE Tickets SET holder_id = @ayse, qr_token = SHA2(CONCAT('transfer', UUID()), 256) WHERE ticket_id = @tx;

-- Ayse and Can: tickets for the LIVE festival so the gate scanner can be demoed
SET @tierF2Gen = (SELECT tier_id FROM TicketTiers WHERE festival_id = @f2 AND tier_name = 'General');
INSERT INTO Orders (buyer_id, festival_id, status, created_at, expires_at, paid_at)
VALUES (@ayse, @f2, 'PAID', NOW() - INTERVAL 10 DAY, NOW() - INTERVAL 10 DAY + INTERVAL 10 MINUTE, NOW() - INTERVAL 10 DAY + INTERVAL 1 MINUTE);
SET @o4 = LAST_INSERT_ID();
INSERT INTO Tickets (order_id, tier_id, holder_id, qr_token, issued_at) VALUES
 (@o4, @tierF2Gen, @ayse, SHA2(CONCAT('live1', UUID()), 256), NOW() - INTERVAL 10 DAY),
 (@o4, @tierF2Gen, @can,  SHA2(CONCAT('live2', UUID()), 256), NOW() - INTERVAL 10 DAY);
INSERT INTO Payments (order_id, payment_type, amount, method, card_last4, status, provider_ref, processed_at)
VALUES (@o4, 'CHARGE', 3000.00, 'CARD', '1881', 'CAPTURED', 'DEMO-AYSE-F2-0001', NOW() - INTERVAL 10 DAY + INTERVAL 1 MINUTE);

-- Elif: Antalya Sunset Sessions (5 days out: 0 % refund band, transfer still open)
SET @tierF4 = (SELECT tier_id FROM TicketTiers WHERE festival_id = @f4 LIMIT 1);
INSERT INTO Orders (buyer_id, festival_id, status, created_at, expires_at, paid_at)
VALUES (@elif, @f4, 'PAID', NOW() - INTERVAL 4 DAY, NOW() - INTERVAL 4 DAY + INTERVAL 10 MINUTE, NOW() - INTERVAL 4 DAY + INTERVAL 1 MINUTE);
SET @o5 = LAST_INSERT_ID();
INSERT INTO Tickets (order_id, tier_id, holder_id, qr_token, issued_at)
VALUES (@o5, @tierF4, @elif, SHA2(CONCAT('elif1', UUID()), 256), NOW() - INTERVAL 4 DAY);
INSERT INTO Payments (order_id, payment_type, amount, method, status, provider_ref, processed_at)
VALUES (@o5, 'CHARGE', 1100.00, 'BANK_TRANSFER', 'CAPTURED', 'DEMO-ELIF-F4-0001', NOW() - INTERVAL 4 DAY + INTERVAL 1 MINUTE);

-- A declined card attempt (FAILED rows stay in the ledger but get no invoice)
INSERT INTO Payments (order_id, payment_type, amount, method, card_last4, status, provider_ref, processed_at)
VALUES (@o5, 'CHARGE', 1100.00, 'CARD', '0002', 'FAILED', 'DEMO-ELIF-F4-DECLINED', NOW() - INTERVAL 4 DAY);

-- ------------------------------------------------------------- Vendors
INSERT INTO Vendors (manager_id, legal_name, tax_number, category, license_expiry, hygiene_cert_expiry, status) VALUES
 (@vm1, 'Anadolu Lezzetleri Gida Ltd.',  '1234567890', 'FOOD',     CURDATE() + INTERVAL 400 DAY, CURDATE() + INTERVAL 200 DAY, 'ACTIVE'),
 (@vm1, 'Kahve Duragi Icecek A.S.',      '2345678901', 'BEVERAGE', CURDATE() + INTERVAL 300 DAY, CURDATE() + INTERVAL 150 DAY, 'ACTIVE'),
 (@vm2, 'Retro Merch Tekstil',           '3456789012', 'MERCH',    CURDATE() + INTERVAL 500 DAY, NULL,                        'ACTIVE'),
 (@vm2, 'Gece Atistirmalik Gida',        '4567890123', 'FOOD',     CURDATE() + INTERVAL 365 DAY, CURDATE() + INTERVAL 20 DAY,  'ACTIVE'),
 (@vm2, 'Festival Power Services',       '5678901234', 'SERVICE',  CURDATE() + INTERVAL 200 DAY, NULL,                        'PENDING_REVIEW'),
 (@vm1, 'Ege Dondurma Gida',             '6789012345', 'FOOD',     CURDATE() + INTERVAL 250 DAY, CURDATE() + INTERVAL 120 DAY, 'ACTIVE'),
 (@vm2, 'Limonata Bahcesi Icecek',       '7890123456', 'BEVERAGE', CURDATE() + INTERVAL 10 DAY,  CURDATE() + INTERVAL 10 DAY,  'ACTIVE'),
 (@vm1, 'Sahte Bilet Satici Ltd.',       '8901234567', 'MERCH',    CURDATE() + INTERVAL 300 DAY, NULL,                        'BLACKLISTED');

SET @v1 = (SELECT vendor_id FROM Vendors WHERE tax_number = '1234567890');
SET @v2 = (SELECT vendor_id FROM Vendors WHERE tax_number = '2345678901');
SET @v3 = (SELECT vendor_id FROM Vendors WHERE tax_number = '3456789012');
SET @v4 = (SELECT vendor_id FROM Vendors WHERE tax_number = '4567890123');
SET @v6 = (SELECT vendor_id FROM Vendors WHERE tax_number = '6789012345');

-- -------------------------------------------------------------- Stalls
INSERT INTO Stalls (festival_id, stall_code, zone, size_m2, has_power, base_fee) VALUES
 (@f1, 'F-01', 'FOOD_COURT', 12.00, TRUE,  15000.00),
 (@f1, 'F-02', 'FOOD_COURT', 12.00, TRUE,  15000.00),
 (@f1, 'F-03', 'FOOD_COURT', 9.00,  TRUE,  12000.00),
 (@f1, 'F-04', 'FOOD_COURT', 9.00,  FALSE, 9000.00),
 (@f1, 'F-05', 'FOOD_COURT', 16.00, TRUE,  19000.00),
 (@f1, 'F-06', 'FOOD_COURT', 16.00, TRUE,  19000.00),
 (@f1, 'M-01', 'MAIN_STAGE', 8.00,  TRUE,  22000.00),
 (@f1, 'M-02', 'MAIN_STAGE', 8.00,  TRUE,  22000.00),
 (@f1, 'M-03', 'MAIN_STAGE', 6.00,  FALSE, 16000.00),
 (@f1, 'C-01', 'CAMPING',    10.00, FALSE, 7000.00),
 (@f1, 'C-02', 'CAMPING',    10.00, TRUE,  8500.00),
 (@f1, 'E-01', 'ENTRANCE',   6.00,  TRUE,  11000.00),
 (@f2, 'F-01', 'FOOD_COURT', 12.00, TRUE,  14000.00),
 (@f2, 'F-02', 'FOOD_COURT', 12.00, TRUE,  14000.00),
 (@f2, 'M-01', 'MAIN_STAGE', 8.00,  TRUE,  20000.00),
 (@f3, 'F-01', 'FOOD_COURT', 10.00, TRUE,  9000.00),
 (@f3, 'F-02', 'FOOD_COURT', 10.00, FALSE, 7000.00),
 (@f3, 'E-01', 'ENTRANCE',   6.00,  TRUE,  6500.00),
 (@f4, 'F-01', 'FOOD_COURT', 10.00, TRUE,  8000.00),
 (@f4, 'B-01', 'MAIN_STAGE', 8.00,  TRUE,  9500.00),
 (@f5, 'F-01', 'FOOD_COURT', 12.00, TRUE,  13000.00),
 (@f5, 'C-01', 'CAMPING',    10.00, FALSE, 6000.00),
 (@f6, 'F-01', 'FOOD_COURT', 12.00, TRUE,  10000.00),
 (@f6, 'M-01', 'MAIN_STAGE', 8.00,  TRUE,  15000.00);

-- ---------------------------------------------------- Stall allocations
-- (1) Approved + paid: Anadolu Lezzetleri on F-01, Istanbul Sound Festival
INSERT INTO StallAllocations (vendor_id, stall_id, agreed_fee, applied_at)
VALUES (@v1, (SELECT stall_id FROM Stalls WHERE festival_id = @f1 AND stall_code = 'F-01'), 14000.00, NOW() - INTERVAL 12 DAY);
SET @a1 = LAST_INSERT_ID();
UPDATE StallAllocations SET status = 'APPROVED', approved_at = NOW() - INTERVAL 10 DAY, reviewed_by = @org WHERE allocation_id = @a1;
INSERT INTO Payments (allocation_id, payment_type, amount, method, status, provider_ref, processed_at)
VALUES (@a1, 'CHARGE', 14000.00, 'BANK_TRANSFER', 'CAPTURED', 'DEMO-STALL-0001', NOW() - INTERVAL 8 DAY);

-- (2) Approved, fee still due: Kahve Duragi on F-02 (7-day deadline running, Rule 11)
INSERT INTO StallAllocations (vendor_id, stall_id, agreed_fee, applied_at)
VALUES (@v2, (SELECT stall_id FROM Stalls WHERE festival_id = @f1 AND stall_code = 'F-02'), 15000.00, NOW() - INTERVAL 4 DAY);
SET @a2 = LAST_INSERT_ID();
UPDATE StallAllocations SET status = 'APPROVED', approved_at = NOW() - INTERVAL 2 DAY, reviewed_by = @org WHERE allocation_id = @a2;

-- (3-5) Pending applications waiting for the organizer
INSERT INTO StallAllocations (vendor_id, stall_id, agreed_fee, applied_at) VALUES
 (@v3, (SELECT stall_id FROM Stalls WHERE festival_id = @f1 AND stall_code = 'M-01'), 22000.00, NOW() - INTERVAL 1 DAY),
 (@v3, (SELECT stall_id FROM Stalls WHERE festival_id = @f1 AND stall_code = 'F-02'), 15000.00, NOW() - INTERVAL 1 DAY),
 (@v4, (SELECT stall_id FROM Stalls WHERE festival_id = @f3 AND stall_code = 'F-01'), 9000.00,  NOW() - INTERVAL 2 DAY);

-- (6) Rejected application (history)
INSERT INTO StallAllocations (vendor_id, stall_id, agreed_fee, applied_at)
VALUES (@v3, (SELECT stall_id FROM Stalls WHERE festival_id = @f1 AND stall_code = 'E-01'), 11000.00, NOW() - INTERVAL 9 DAY);
UPDATE StallAllocations SET status = 'REJECTED', reviewed_by = @org WHERE allocation_id = LAST_INSERT_ID();

-- (7) Approved, paid, then cancelled by the vendor > 21 days before start: full refund (Rule 11)
INSERT INTO StallAllocations (vendor_id, stall_id, agreed_fee, applied_at)
VALUES (@v6, (SELECT stall_id FROM Stalls WHERE festival_id = @f1 AND stall_code = 'F-03'), 12000.00, NOW() - INTERVAL 20 DAY);
SET @a7 = LAST_INSERT_ID();
UPDATE StallAllocations SET status = 'APPROVED', approved_at = NOW() - INTERVAL 19 DAY, reviewed_by = @org WHERE allocation_id = @a7;
INSERT INTO Payments (allocation_id, payment_type, amount, method, status, provider_ref, processed_at)
VALUES (@a7, 'CHARGE', 12000.00, 'BANK_TRANSFER', 'CAPTURED', 'DEMO-STALL-0004', NOW() - INTERVAL 17 DAY);
INSERT INTO Payments (allocation_id, payment_type, amount, method, status, provider_ref, processed_at)
VALUES (@a7, 'REFUND', 12000.00, 'BANK_TRANSFER', 'CAPTURED', 'DEMO-STALL-0004-R1', NOW() - INTERVAL 6 DAY);
UPDATE StallAllocations SET status = 'CANCELLED', cancelled_at = NOW() - INTERVAL 6 DAY WHERE allocation_id = @a7;

-- (8-9) Bosphorus Beats (live): two approved + paid stalls
INSERT INTO StallAllocations (vendor_id, stall_id, agreed_fee, applied_at)
VALUES (@v1, (SELECT stall_id FROM Stalls WHERE festival_id = @f2 AND stall_code = 'F-01'), 14000.00, NOW() - INTERVAL 40 DAY);
SET @a3 = LAST_INSERT_ID();
UPDATE StallAllocations SET status = 'APPROVED', approved_at = NOW() - INTERVAL 38 DAY, reviewed_by = @org WHERE allocation_id = @a3;
INSERT INTO Payments (allocation_id, payment_type, amount, method, status, provider_ref, processed_at)
VALUES (@a3, 'CHARGE', 14000.00, 'CARD', 'CAPTURED', 'DEMO-STALL-0002', NOW() - INTERVAL 35 DAY);

INSERT INTO StallAllocations (vendor_id, stall_id, agreed_fee, applied_at)
VALUES (@v3, (SELECT stall_id FROM Stalls WHERE festival_id = @f2 AND stall_code = 'M-01'), 18000.00, NOW() - INTERVAL 40 DAY);
SET @a4 = LAST_INSERT_ID();
UPDATE StallAllocations SET status = 'APPROVED', approved_at = NOW() - INTERVAL 37 DAY, reviewed_by = @org WHERE allocation_id = @a4;
INSERT INTO Payments (allocation_id, payment_type, amount, method, status, provider_ref, processed_at)
VALUES (@a4, 'CHARGE', 18000.00, 'BANK_TRANSFER', 'CAPTURED', 'DEMO-STALL-0003', NOW() - INTERVAL 33 DAY);

-- (10-11) Ankara Rock Nights (finished): two approved + paid stalls
INSERT INTO StallAllocations (vendor_id, stall_id, agreed_fee, applied_at)
VALUES (@v2, (SELECT stall_id FROM Stalls WHERE festival_id = @f6 AND stall_code = 'F-01'), 10000.00, NOW() - INTERVAL 75 DAY);
SET @a10 = LAST_INSERT_ID();
UPDATE StallAllocations SET status = 'APPROVED', approved_at = NOW() - INTERVAL 73 DAY, reviewed_by = @org WHERE allocation_id = @a10;
INSERT INTO Payments (allocation_id, payment_type, amount, method, status, provider_ref, processed_at)
VALUES (@a10, 'CHARGE', 10000.00, 'BANK_TRANSFER', 'CAPTURED', 'DEMO-STALL-0005', NOW() - INTERVAL 70 DAY);
INSERT INTO StallAllocations (vendor_id, stall_id, agreed_fee, applied_at)
VALUES (@v3, (SELECT stall_id FROM Stalls WHERE festival_id = @f6 AND stall_code = 'M-01'), 14500.00, NOW() - INTERVAL 75 DAY);
SET @a11 = LAST_INSERT_ID();
UPDATE StallAllocations SET status = 'APPROVED', approved_at = NOW() - INTERVAL 72 DAY, reviewed_by = @org WHERE allocation_id = @a11;
INSERT INTO Payments (allocation_id, payment_type, amount, method, card_last4, status, provider_ref, processed_at)
VALUES (@a11, 'CHARGE', 14500.00, 'CARD', '7731', 'CAPTURED', 'DEMO-STALL-0006', NOW() - INTERVAL 69 DAY);

-- ------------------------------------------- Festival lifecycle moves
-- Bosphorus Beats is running now; Ankara Rock Nights 2025 already finished.
UPDATE Festivals SET status = 'LIVE' WHERE festival_id IN (@f2, @f6);

-- Gate scans for the completed festival: ~90 % of holders came in.
-- Ticket ids are random UUIDs, so tickets are numbered with ROW_NUMBER (n) to keep
-- every run identical: same counts, same times.
INSERT INTO GateScans (ticket_id, staff_id, gate_code, direction, result, scanned_at)
SELECT x.ticket_id, IF(x.n MOD 2 = 0, @gate, @gate2),
       ELT(1 + (x.n MOD 3), 'NORTH-1', 'NORTH-2', 'SOUTH-1'), 'IN', 'ACCEPTED',
       TIMESTAMP(x.start_date) + INTERVAL (16 * 60 + ((x.n * 37) MOD 300)) MINUTE
  FROM (SELECT tk.ticket_id, f.start_date, ROW_NUMBER() OVER (ORDER BY tk.order_id, tk.ticket_id) AS n
          FROM Tickets tk JOIN TicketTiers t ON t.tier_id = tk.tier_id JOIN Festivals f ON f.festival_id = t.festival_id
         WHERE t.festival_id = @f6) x
 WHERE (x.n MOD 10) <> 0;
UPDATE Tickets tk JOIN TicketTiers t ON t.tier_id = tk.tier_id
   SET tk.status = 'CHECKED_IN'
 WHERE t.festival_id = @f6 AND tk.ticket_id IN (SELECT ticket_id FROM GateScans);
UPDATE Festivals SET status = 'COMPLETED' WHERE festival_id = @f6;

-- Live festival: about half the crowd is in, a few went out again, some duplicate attempts
INSERT INTO GateScans (ticket_id, staff_id, gate_code, direction, result, scanned_at)
SELECT x.ticket_id, @gate, ELT(1 + (x.n MOD 3), 'NORTH-1', 'NORTH-2', 'SOUTH-1'), 'IN', 'ACCEPTED',
       NOW() - INTERVAL (30 + ((x.n * 53) MOD 600)) MINUTE
  FROM (SELECT tk.ticket_id, ROW_NUMBER() OVER (ORDER BY tk.order_id, tk.ticket_id) AS n
          FROM Tickets tk JOIN TicketTiers t ON t.tier_id = tk.tier_id
         WHERE t.festival_id = @f2 AND tk.order_id <> @o4) x
 WHERE (x.n MOD 2) = 0;
UPDATE Tickets tk JOIN TicketTiers t ON t.tier_id = tk.tier_id
   SET tk.status = 'CHECKED_IN'
 WHERE t.festival_id = @f2 AND tk.ticket_id IN (SELECT ticket_id FROM GateScans);
INSERT INTO GateScans (ticket_id, staff_id, gate_code, direction, result, scanned_at)
SELECT gs.ticket_id, @gate, 'SOUTH-1', 'OUT', 'ACCEPTED', gs.scanned_at + INTERVAL 20 MINUTE
  FROM GateScans gs JOIN Tickets tk ON tk.ticket_id = gs.ticket_id JOIN TicketTiers t ON t.tier_id = tk.tier_id
 WHERE t.festival_id = @f2 AND (gs.scan_id MOD 7) = 0;
INSERT INTO GateScans (ticket_id, staff_id, gate_code, direction, result, scanned_at)
SELECT gs.ticket_id, @gate2, 'NORTH-2', 'IN', 'REJECTED_DUPLICATE', gs.scanned_at + INTERVAL 3 SECOND
  FROM GateScans gs JOIN Tickets tk ON tk.ticket_id = gs.ticket_id JOIN TicketTiers t ON t.tier_id = tk.tier_id
 WHERE t.festival_id = @f2 AND gs.direction = 'IN' AND gs.result = 'ACCEPTED' AND (gs.scan_id MOD 11) = 0;

-- --------------------------------------------- Legal documents (gapless)
-- Every CAPTURED payment gets exactly one document, numbered in the order the
-- money moved (processed_at), through the same procedure the application uses.
DELIMITER $$
CREATE PROCEDURE seed_documents()
BEGIN
  DECLARE done INT DEFAULT 0;
  DECLARE v_id BIGINT UNSIGNED;
  DECLARE v_at DATETIME;
  DECLARE cur CURSOR FOR
    SELECT payment_id, processed_at FROM Payments
     WHERE status = 'CAPTURED' ORDER BY processed_at, payment_id;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET done = 1;
  OPEN cur;
  next_payment: LOOP
    FETCH cur INTO v_id, v_at;
    IF done THEN LEAVE next_payment; END IF;
    CALL sp_issue_document(v_id, v_at, @doc_no);
  END LOOP;
  CLOSE cur;
END$$
DELIMITER ;
CALL seed_documents();
DROP PROCEDURE seed_documents;

-- ------------------------------------------------------------ Summary
SELECT 'Roles' AS table_name, COUNT(*) AS row_count FROM Roles
UNION ALL SELECT 'Users', COUNT(*) FROM Users
UNION ALL SELECT 'Venues', COUNT(*) FROM Venues
UNION ALL SELECT 'Festivals', COUNT(*) FROM Festivals
UNION ALL SELECT 'TicketTiers', COUNT(*) FROM TicketTiers
UNION ALL SELECT 'Orders', COUNT(*) FROM Orders
UNION ALL SELECT 'Tickets', COUNT(*) FROM Tickets
UNION ALL SELECT 'TicketTransfers', COUNT(*) FROM TicketTransfers
UNION ALL SELECT 'Payments', COUNT(*) FROM Payments
UNION ALL SELECT 'Invoices', COUNT(*) FROM Invoices
UNION ALL SELECT 'DocumentSequences', COUNT(*) FROM DocumentSequences
UNION ALL SELECT 'Vendors', COUNT(*) FROM Vendors
UNION ALL SELECT 'Stalls', COUNT(*) FROM Stalls
UNION ALL SELECT 'StallAllocations', COUNT(*) FROM StallAllocations
UNION ALL SELECT 'GateScans', COUNT(*) FROM GateScans;
