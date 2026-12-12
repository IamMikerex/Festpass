-- =====================================================================
-- FestPass: Music Festival Ticketing & Vendor Management System
-- Squad 24 · Database Systems I · Lab 3 (Final) · MASTER DDL
--
-- Target: MySQL 8.0.16+ (CHECK constraints enforced), InnoDB, utf8mb4.
-- Run order:  01_schema_ddl.sql  ->  02_data_seed.sql  ->  03_business_queries.sql
-- MySQL Workbench: File > Open SQL Script > this file > Execute (lightning icon).
-- CLI:            mysql -u root -p < sql/01_schema_ddl.sql
--
-- Contents
--   Part 1  15 tables (creation order respects every foreign key)
--   Part 2  reference data the schema needs (Roles, document counters)
--   Part 3  stored functions (KVKK masking, refund rate, role lookup)
--   Part 4  stored procedures (ticket purchase with FOR UPDATE, gapless documents)
--   Part 5  triggers (business rules spanning several rows or tables)
--   Part 6  views (Steve Conger rule: calculated values are derived, never stored)
--
-- Lab 3 schema changes compared with Lab 1 / Lab 2 (full log in docs/):
--   * Users.role ENUM  ->  Roles lookup table + Users.role_id FK (1 user : 1 role)
--   * Festivals.venue_name/city  ->  Venues table + Festivals.venue_id FK (removes
--     the transitive dependency festival_id -> venue_name -> city)
--   * StallAllocations.cancelled_at added (Rule 11 audit gap from Lab 2)
--   * Payments.card_last4 added (only the last 4 digits; PAN is never stored)
--   * DocumentSequences + Invoices added (gapless legal numbering, KVKK/VUK)
-- =====================================================================

DROP DATABASE IF EXISTS festpass;
CREATE DATABASE festpass CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE festpass;

-- =====================================================================
-- Part 1: tables
-- =====================================================================

-- ---------------------------------------------------------------------
-- T1) Roles: one row per access role. Each user has exactly ONE role
-- (Lab 1 single-logon model), so Users -> Roles is many-to-one via a FK.
-- No junction table is needed because no user holds two roles.
-- ---------------------------------------------------------------------
CREATE TABLE Roles (
  role_id           TINYINT UNSIGNED NOT NULL AUTO_INCREMENT,
  role_name         VARCHAR(30)      NOT NULL,
  role_description  VARCHAR(255)     NOT NULL,
  PRIMARY KEY (role_id),
  CONSTRAINT uq_roles_name UNIQUE (role_name),
  CONSTRAINT chk_roles_name CHECK (REGEXP_LIKE(role_name, '^[A-Z][A-Z_]{2,29}$', 'c'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T2) Users: single logon for every human actor.
-- ---------------------------------------------------------------------
CREATE TABLE Users (
  user_id         BIGINT UNSIGNED  NOT NULL AUTO_INCREMENT,
  role_id         TINYINT UNSIGNED NOT NULL,
  email           VARCHAR(150)     NOT NULL,
  password_hash   CHAR(60)         NOT NULL,
  full_name       VARCHAR(100)     NOT NULL,
  phone           VARCHAR(20)      NULL,
  date_of_birth   DATE             NOT NULL,
  account_status  ENUM('ACTIVE','SUSPENDED','DELETED') NOT NULL DEFAULT 'ACTIVE',
  created_at      TIMESTAMP        NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (user_id),
  CONSTRAINT uq_users_email UNIQUE (email),
  CONSTRAINT uq_users_phone UNIQUE (phone),
  KEY idx_users_role (role_id),
  CONSTRAINT fk_users_role FOREIGN KEY (role_id)
    REFERENCES Roles(role_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT chk_users_dob   CHECK (date_of_birth > '1900-01-01'),
  CONSTRAINT chk_users_email CHECK (email LIKE '%_@_%._%'),
  CONSTRAINT chk_users_bcrypt CHECK (password_hash LIKE '$2%')
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T3) Venues: a physical site. Reused by many festival editions.
-- ---------------------------------------------------------------------
CREATE TABLE Venues (
  venue_id        BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  venue_name      VARCHAR(120)    NOT NULL,
  city            VARCHAR(60)     NOT NULL,
  PRIMARY KEY (venue_id),
  CONSTRAINT uq_venues_name_city UNIQUE (venue_name, city),
  KEY idx_venues_city (city)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T4) Festivals: one edition of a festival (Rules 2, 4, 5, 6, 7, 12).
-- ---------------------------------------------------------------------
CREATE TABLE Festivals (
  festival_id     BIGINT UNSIGNED  NOT NULL AUTO_INCREMENT,
  organizer_id    BIGINT UNSIGNED  NOT NULL,
  venue_id        BIGINT UNSIGNED  NOT NULL,
  name            VARCHAR(120)     NOT NULL,
  start_date      DATE             NOT NULL,
  end_date        DATE             NOT NULL,
  daily_capacity  INT UNSIGNED     NOT NULL,
  min_age         TINYINT UNSIGNED NOT NULL DEFAULT 16,
  status          ENUM('DRAFT','ON_SALE','LIVE','COMPLETED','CANCELLED') NOT NULL DEFAULT 'DRAFT',
  PRIMARY KEY (festival_id),
  CONSTRAINT uq_festivals_name_start UNIQUE (name, start_date),
  KEY idx_festivals_status_start (status, start_date),
  CONSTRAINT fk_festivals_organizer FOREIGN KEY (organizer_id)
    REFERENCES Users(user_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_festivals_venue FOREIGN KEY (venue_id)
    REFERENCES Venues(venue_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT chk_festivals_dates    CHECK (end_date >= start_date),
  CONSTRAINT chk_festivals_capacity CHECK (daily_capacity > 0),
  CONSTRAINT chk_festivals_min_age  CHECK (min_age BETWEEN 0 AND 21)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T5) TicketTiers: priced admission category with quota (Rules 1, 2, 12).
-- ---------------------------------------------------------------------
CREATE TABLE TicketTiers (
  tier_id         BIGINT UNSIGNED  NOT NULL AUTO_INCREMENT,
  festival_id     BIGINT UNSIGNED  NOT NULL,
  tier_name       VARCHAR(60)      NOT NULL,
  price           DECIMAL(10,2)    NOT NULL,
  quota           INT UNSIGNED     NOT NULL,
  max_per_order   TINYINT UNSIGNED NOT NULL DEFAULT 6,
  sale_start      DATETIME         NOT NULL,
  sale_end        DATETIME         NOT NULL,
  PRIMARY KEY (tier_id),
  CONSTRAINT uq_tiers_festival_name UNIQUE (festival_id, tier_name),
  CONSTRAINT fk_tiers_festival FOREIGN KEY (festival_id)
    REFERENCES Festivals(festival_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT chk_tiers_price  CHECK (price >= 0),
  CONSTRAINT chk_tiers_quota  CHECK (quota > 0),
  CONSTRAINT chk_tiers_max    CHECK (max_per_order BETWEEN 1 AND 10),
  CONSTRAINT chk_tiers_window CHECK (sale_end > sale_start)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T6) Orders: one checkout = the 10-minute hold (Rules 1, 3, 13).
-- festival_id is a documented, trigger-guarded redundancy (see docs).
-- ---------------------------------------------------------------------
CREATE TABLE Orders (
  order_id        BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  buyer_id        BIGINT UNSIGNED NOT NULL,
  festival_id     BIGINT UNSIGNED NOT NULL,
  status          ENUM('PENDING','PAID','EXPIRED','CANCELLED','REFUNDED') NOT NULL DEFAULT 'PENDING',
  created_at      DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
  expires_at      DATETIME        NOT NULL,
  paid_at         DATETIME        NULL,
  PRIMARY KEY (order_id),
  KEY idx_orders_buyer_festival (buyer_id, festival_id, status),
  KEY idx_orders_status_expires (status, expires_at),
  KEY idx_orders_festival_status (festival_id, status),
  CONSTRAINT fk_orders_buyer FOREIGN KEY (buyer_id)
    REFERENCES Users(user_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_orders_festival FOREIGN KEY (festival_id)
    REFERENCES Festivals(festival_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT chk_orders_expiry CHECK (expires_at > created_at),
  CONSTRAINT chk_orders_paid   CHECK (paid_at IS NULL OR paid_at >= created_at),
  CONSTRAINT chk_orders_paid_status CHECK (status NOT IN ('PAID','REFUNDED') OR paid_at IS NOT NULL)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T7) Tickets: one named admission right (Rules 2, 4, 5, 6, 8).
-- ---------------------------------------------------------------------
CREATE TABLE Tickets (
  ticket_id       CHAR(36)        NOT NULL DEFAULT (UUID()),
  order_id        BIGINT UNSIGNED NOT NULL,
  tier_id         BIGINT UNSIGNED NOT NULL,
  holder_id       BIGINT UNSIGNED NOT NULL,
  qr_token        CHAR(64)        NOT NULL,
  status          ENUM('VALID','CHECKED_IN','REFUNDED','VOID') NOT NULL DEFAULT 'VALID',
  issued_at       DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (ticket_id),
  CONSTRAINT uq_tickets_qr UNIQUE (qr_token),
  KEY idx_tickets_tier_status (tier_id, status),
  KEY idx_tickets_holder (holder_id),
  KEY idx_tickets_order (order_id),
  CONSTRAINT fk_tickets_order FOREIGN KEY (order_id)
    REFERENCES Orders(order_id) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT fk_tickets_tier FOREIGN KEY (tier_id)
    REFERENCES TicketTiers(tier_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_tickets_holder FOREIGN KEY (holder_id)
    REFERENCES Users(user_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT chk_tickets_qr CHECK (REGEXP_LIKE(qr_token, '^[0-9a-f]{64}$', 'c'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T8) TicketTransfers: immutable history; UNIQUE(ticket_id) = at most one (Rule 5).
-- MySQL forbids CHECK constraints on FK columns that have a referential
-- action (CASCADE / SET NULL), so the user FKs use ON UPDATE RESTRICT.
-- ---------------------------------------------------------------------
CREATE TABLE TicketTransfers (
  transfer_id     BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  ticket_id       CHAR(36)        NOT NULL,
  from_user_id    BIGINT UNSIGNED NOT NULL,
  to_user_id      BIGINT UNSIGNED NOT NULL,
  transferred_at  DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (transfer_id),
  CONSTRAINT uq_transfers_ticket UNIQUE (ticket_id),
  KEY idx_transfers_from (from_user_id),
  KEY idx_transfers_to (to_user_id),
  CONSTRAINT fk_transfers_ticket FOREIGN KEY (ticket_id)
    REFERENCES Tickets(ticket_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_transfers_from FOREIGN KEY (from_user_id)
    REFERENCES Users(user_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT fk_transfers_to FOREIGN KEY (to_user_id)
    REFERENCES Users(user_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT chk_transfers_users CHECK (to_user_id <> from_user_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T9) Vendors: legal entity with tax identity and document expiry (Rule 9).
-- ---------------------------------------------------------------------
CREATE TABLE Vendors (
  vendor_id            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  manager_id           BIGINT UNSIGNED NOT NULL,
  legal_name           VARCHAR(150)    NOT NULL,
  tax_number           CHAR(10)        NOT NULL,
  category             ENUM('FOOD','BEVERAGE','MERCH','SERVICE') NOT NULL,
  license_expiry       DATE            NOT NULL,
  hygiene_cert_expiry  DATE            NULL,
  status               ENUM('PENDING_REVIEW','ACTIVE','BLACKLISTED') NOT NULL DEFAULT 'PENDING_REVIEW',
  PRIMARY KEY (vendor_id),
  CONSTRAINT uq_vendors_tax UNIQUE (tax_number),
  KEY idx_vendors_manager (manager_id),
  CONSTRAINT fk_vendors_manager FOREIGN KEY (manager_id)
    REFERENCES Users(user_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT chk_vendors_tax CHECK (REGEXP_LIKE(tax_number, '^[0-9]{10}$')),
  CONSTRAINT chk_vendors_hygiene CHECK (category NOT IN ('FOOD','BEVERAGE') OR hygiene_cert_expiry IS NOT NULL)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T10) Stalls: weak entity, identified by (festival_id, stall_code).
-- ---------------------------------------------------------------------
CREATE TABLE Stalls (
  stall_id        BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  festival_id     BIGINT UNSIGNED NOT NULL,
  stall_code      VARCHAR(10)     NOT NULL,
  zone            ENUM('FOOD_COURT','MAIN_STAGE','CAMPING','ENTRANCE') NOT NULL,
  size_m2         DECIMAL(5,2)    NOT NULL,
  has_power       BOOLEAN         NOT NULL DEFAULT FALSE,
  base_fee        DECIMAL(10,2)   NOT NULL,
  PRIMARY KEY (stall_id),
  CONSTRAINT uq_stalls_code UNIQUE (festival_id, stall_code),
  CONSTRAINT fk_stalls_festival FOREIGN KEY (festival_id)
    REFERENCES Festivals(festival_id) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT chk_stalls_size CHECK (size_m2 > 0),
  CONSTRAINT chk_stalls_fee  CHECK (base_fee >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T11) StallAllocations: junction table resolving Vendors M:N Stalls
-- (Rules 9, 10, 11). approved_marker is a technical helper that lets a
-- UNIQUE index allow many non-approved rows but only ONE approved row per stall.
-- ---------------------------------------------------------------------
CREATE TABLE StallAllocations (
  allocation_id   BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  vendor_id       BIGINT UNSIGNED NOT NULL,
  stall_id        BIGINT UNSIGNED NOT NULL,
  status          ENUM('APPLIED','APPROVED','REJECTED','CANCELLED') NOT NULL DEFAULT 'APPLIED',
  agreed_fee      DECIMAL(10,2)   NOT NULL,
  applied_at      DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
  approved_at     DATETIME        NULL,
  cancelled_at    DATETIME        NULL,
  reviewed_by     BIGINT UNSIGNED NULL,
  approved_marker TINYINT GENERATED ALWAYS AS (IF(status = 'APPROVED', 1, NULL)) STORED,
  PRIMARY KEY (allocation_id),
  CONSTRAINT uq_alloc_one_approved UNIQUE (stall_id, approved_marker),
  KEY idx_alloc_vendor (vendor_id, status),
  KEY idx_alloc_reviewer (reviewed_by),
  CONSTRAINT fk_alloc_vendor FOREIGN KEY (vendor_id)
    REFERENCES Vendors(vendor_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_alloc_stall FOREIGN KEY (stall_id)
    REFERENCES Stalls(stall_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_alloc_reviewer FOREIGN KEY (reviewed_by)
    REFERENCES Users(user_id) ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT chk_alloc_fee       CHECK (agreed_fee >= 0),
  CONSTRAINT chk_alloc_approved  CHECK (status <> 'APPROVED' OR approved_at IS NOT NULL),
  CONSTRAINT chk_alloc_cancelled CHECK (status <> 'CANCELLED' OR cancelled_at IS NOT NULL)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T12) Payments: one money ledger, exclusive arc order XOR allocation (Rule 13).
-- card_last4 is the ONLY card data kept (PCI-DSS / KVKK data minimisation).
-- ---------------------------------------------------------------------
CREATE TABLE Payments (
  payment_id      BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  order_id        BIGINT UNSIGNED NULL,
  allocation_id   BIGINT UNSIGNED NULL,
  payment_type    ENUM('CHARGE','REFUND') NOT NULL,
  amount          DECIMAL(10,2)   NOT NULL,
  currency        CHAR(3)         NOT NULL DEFAULT 'TRY',
  method          ENUM('CARD','BANK_TRANSFER','WALLET') NOT NULL,
  card_last4      CHAR(4)         NULL,
  status          ENUM('AUTHORIZED','CAPTURED','FAILED') NOT NULL,
  provider_ref    VARCHAR(64)     NOT NULL,
  processed_at    DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (payment_id),
  CONSTRAINT uq_payments_provider_ref UNIQUE (provider_ref),
  KEY idx_payments_processed (processed_at),
  KEY idx_payments_order (order_id, payment_type, status),
  KEY idx_payments_allocation (allocation_id, payment_type, status),
  CONSTRAINT fk_payments_order FOREIGN KEY (order_id)
    REFERENCES Orders(order_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT fk_payments_allocation FOREIGN KEY (allocation_id)
    REFERENCES StallAllocations(allocation_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT chk_payments_amount   CHECK (amount > 0),
  CONSTRAINT chk_payments_arc      CHECK ((order_id IS NULL) <> (allocation_id IS NULL)),
  CONSTRAINT chk_payments_currency CHECK (REGEXP_LIKE(currency, '^[A-Z]{3}$', 'c')),
  CONSTRAINT chk_payments_last4    CHECK (card_last4 IS NULL OR (method = 'CARD' AND REGEXP_LIKE(card_last4, '^[0-9]{4}$')))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T13) DocumentSequences: one counter row per (series, fiscal year).
-- The row is locked with SELECT ... FOR UPDATE while a number is issued,
-- so concurrent transactions queue and can never draw the same number.
-- ---------------------------------------------------------------------
CREATE TABLE DocumentSequences (
  series_code     CHAR(3)           NOT NULL,
  fiscal_year     SMALLINT UNSIGNED NOT NULL,
  last_number     INT UNSIGNED      NOT NULL DEFAULT 0,
  PRIMARY KEY (series_code, fiscal_year),
  CONSTRAINT chk_docseq_series CHECK (series_code IN ('FPI','FPC')),
  CONSTRAINT chk_docseq_year   CHECK (fiscal_year BETWEEN 2020 AND 2100)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T14) Invoices: legal documents with gapless numbers.
--   FPI = invoice for a captured CHARGE, FPC = credit note for a captured REFUND.
--   A document is never deleted and its number never changes; a mistaken
--   document is CANCELLED (number stays used), never renumbered.
-- ---------------------------------------------------------------------
CREATE TABLE Invoices (
  invoice_id      BIGINT UNSIGNED   NOT NULL AUTO_INCREMENT,
  payment_id      BIGINT UNSIGNED   NOT NULL,
  series_code     CHAR(3)           NOT NULL,
  fiscal_year     SMALLINT UNSIGNED NOT NULL,
  sequence_no     INT UNSIGNED      NOT NULL,
  status          ENUM('ISSUED','CANCELLED') NOT NULL DEFAULT 'ISSUED',
  issued_at       DATETIME          NOT NULL DEFAULT CURRENT_TIMESTAMP,
  cancelled_at    DATETIME          NULL,
  cancel_reason   VARCHAR(200)      NULL,
  PRIMARY KEY (invoice_id),
  CONSTRAINT uq_invoices_payment UNIQUE (payment_id),
  CONSTRAINT uq_invoices_number  UNIQUE (series_code, fiscal_year, sequence_no),
  CONSTRAINT fk_invoices_payment FOREIGN KEY (payment_id)
    REFERENCES Payments(payment_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT fk_invoices_sequence FOREIGN KEY (series_code, fiscal_year)
    REFERENCES DocumentSequences(series_code, fiscal_year) ON DELETE RESTRICT ON UPDATE RESTRICT,
  CONSTRAINT chk_invoices_seq    CHECK (sequence_no > 0),
  CONSTRAINT chk_invoices_cancel CHECK ((status = 'CANCELLED') = (cancelled_at IS NOT NULL)),
  -- fiscal_year is stored (it is part of the legal number and of the FK to the counter),
  -- so the dependency issued_at -> fiscal_year is pinned by a CHECK (see normalization proof).
  CONSTRAINT chk_invoices_year   CHECK (fiscal_year = YEAR(issued_at))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- T15) GateScans: append-only scan log (Rule 8 anti-passback, audit trail).
-- ---------------------------------------------------------------------
CREATE TABLE GateScans (
  scan_id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  ticket_id       CHAR(36)        NOT NULL,
  staff_id        BIGINT UNSIGNED NOT NULL,
  gate_code       VARCHAR(10)     NOT NULL,
  direction       ENUM('IN','OUT') NOT NULL,
  result          ENUM('ACCEPTED','REJECTED_DUPLICATE','REJECTED_INVALID','REJECTED_NOT_LIVE') NOT NULL,
  scanned_at      DATETIME(3)     NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (scan_id),
  KEY idx_scans_ticket_time (ticket_id, scanned_at),
  KEY idx_scans_staff (staff_id),
  CONSTRAINT fk_scans_ticket FOREIGN KEY (ticket_id)
    REFERENCES Tickets(ticket_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_scans_staff FOREIGN KEY (staff_id)
    REFERENCES Users(user_id) ON DELETE RESTRICT ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =====================================================================
-- Part 2: reference data required by the triggers and the application
-- =====================================================================
INSERT INTO Roles (role_id, role_name, role_description) VALUES
 (1, 'ATTENDEE',       'Music fan who buys, holds, transfers and refunds tickets'),
 (2, 'ORGANIZER',      'Promoter staff who run festivals, tiers, stalls and vendor approvals'),
 (3, 'VENDOR_MANAGER', 'Manager of food, beverage, merchandise or service businesses that rent stalls'),
 (4, 'GATE_STAFF',     'Access-control worker who scans tickets at the gates'),
 (5, 'AUDITOR',        'Read-only finance and compliance reviewer');

-- Gapless counters for this fiscal year and the next one (series FPI = invoices, FPC = credit notes).
INSERT INTO DocumentSequences (series_code, fiscal_year, last_number) VALUES
 ('FPI', YEAR(CURDATE()), 0), ('FPC', YEAR(CURDATE()), 0),
 ('FPI', YEAR(CURDATE()) + 1, 0), ('FPC', YEAR(CURDATE()) + 1, 0);

-- =====================================================================
-- Part 3: stored functions
-- =====================================================================
DELIMITER $$

-- Role name of a user (used by the triggers that check who may do what).
CREATE FUNCTION fn_user_role(p_user_id BIGINT UNSIGNED) RETURNS VARCHAR(30)
READS SQL DATA
BEGIN
  DECLARE v_role VARCHAR(30);
  SELECT r.role_name INTO v_role FROM Users u JOIN Roles r ON r.role_id = u.role_id WHERE u.user_id = p_user_id;
  RETURN v_role;
END$$

-- KVKK masking: keep the last p_visible characters, star the rest.
-- Works for TCKN (11 digits), VKN (10 digits), phone numbers and card numbers.
CREATE FUNCTION fn_mask_tail(p_value VARCHAR(255), p_visible TINYINT UNSIGNED) RETURNS VARCHAR(255)
DETERMINISTIC NO SQL
BEGIN
  IF p_value IS NULL THEN RETURN NULL; END IF;
  IF CHAR_LENGTH(p_value) <= p_visible THEN RETURN REPEAT('*', CHAR_LENGTH(p_value)); END IF;
  RETURN CONCAT(REPEAT('*', CHAR_LENGTH(p_value) - p_visible), RIGHT(p_value, p_visible));
END$$

-- KVKK masking for e-mail: first letter of the local part + domain.
CREATE FUNCTION fn_mask_email(p_email VARCHAR(150)) RETURNS VARCHAR(150)
DETERMINISTIC NO SQL
BEGIN
  IF p_email IS NULL OR LOCATE('@', p_email) < 2 THEN RETURN p_email; END IF;
  RETURN CONCAT(LEFT(p_email, 1), '***', SUBSTRING(p_email, LOCATE('@', p_email)));
END$$

-- Rule 6 refund band: 90 % >= 30 days, 50 % 7-29 days, 0 % < 7 days.
CREATE FUNCTION fn_refund_rate(p_days_before_start INT) RETURNS DECIMAL(3,2)
DETERMINISTIC NO SQL
BEGIN
  RETURN CASE WHEN p_days_before_start >= 30 THEN 0.90
              WHEN p_days_before_start >= 7  THEN 0.50
              ELSE 0.00 END;
END$$

-- =====================================================================
-- Part 4: stored procedures
-- =====================================================================

-- ---------------------------------------------------------------------
-- Gapless legal document number. MUST be called inside the caller's
-- transaction (it does not commit). Steps:
--   1. lock the (series, year) counter row with SELECT ... FOR UPDATE:
--      concurrent callers wait here, one at a time;
--   2. increment it and insert the document in the same transaction.
-- Counter rows for this year and next year are created in Part 2, so
-- the "open a new counter" branch only runs at a year change.
-- If the surrounding transaction rolls back, the increment rolls back too,
-- so no number is lost. AUTO_INCREMENT is NOT used for this because InnoDB
-- never gives back auto-increment values after a rollback (gaps).
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_issue_document(IN p_payment_id BIGINT UNSIGNED, IN p_issued_at DATETIME,
                                   OUT p_document_no VARCHAR(20))
MODIFIES SQL DATA
BEGIN
  DECLARE v_type VARCHAR(10);
  DECLARE v_status VARCHAR(10);
  DECLARE v_series CHAR(3);
  DECLARE v_year SMALLINT UNSIGNED;
  DECLARE v_next INT UNSIGNED;
  DECLARE v_at DATETIME DEFAULT COALESCE(p_issued_at, NOW());

  SELECT payment_type, status INTO v_type, v_status FROM Payments WHERE payment_id = p_payment_id;
  IF v_type IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payment not found';
  END IF;
  IF v_status <> 'CAPTURED' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Legal documents are issued only for CAPTURED payments';
  END IF;

  SET v_series = IF(v_type = 'CHARGE', 'FPI', 'FPC');
  SET v_year = YEAR(v_at);

  -- Exclusive lock straight away. (An INSERT IGNORE first would take a SHARED lock on the
  -- existing row, and two sessions upgrading S -> X deadlock each other: found by our test.)
  SELECT last_number + 1 INTO v_next
    FROM DocumentSequences WHERE series_code = v_series AND fiscal_year = v_year
     FOR UPDATE;
  IF v_next IS NULL THEN            -- first document of a new year: open the counter
    INSERT INTO DocumentSequences (series_code, fiscal_year, last_number) VALUES (v_series, v_year, 0);
    SELECT last_number + 1 INTO v_next
      FROM DocumentSequences WHERE series_code = v_series AND fiscal_year = v_year
       FOR UPDATE;
  END IF;
  UPDATE DocumentSequences SET last_number = v_next WHERE series_code = v_series AND fiscal_year = v_year;
  INSERT INTO Invoices (payment_id, series_code, fiscal_year, sequence_no, issued_at)
  VALUES (p_payment_id, v_series, v_year, v_next, v_at);
  SET p_document_no = CONCAT(v_series, '-', v_year, '-', LPAD(v_next, 6, '0'));
END$$

-- ---------------------------------------------------------------------
-- Race-condition-safe purchase (Rules 1, 2, 3, 4, 12). Opens its own
-- InnoDB transaction. The tier row is locked with SELECT ... FOR UPDATE,
-- so two buyers of the LAST ticket are serialised: the second one waits,
-- then re-counts and gets 'SOLD_OUT'. Other tiers are not blocked.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_purchase_tickets(IN p_buyer_id BIGINT UNSIGNED, IN p_tier_id BIGINT UNSIGNED, IN p_qty INT,
                                     OUT p_order_id BIGINT UNSIGNED, OUT p_message VARCHAR(120))
MODIFIES SQL DATA
proc: BEGIN
  DECLARE v_quota INT UNSIGNED;
  DECLARE v_max TINYINT UNSIGNED;
  DECLARE v_festival BIGINT UNSIGNED;
  DECLARE v_fstatus VARCHAR(20);
  DECLARE v_used INT DEFAULT 0;
  DECLARE v_held INT DEFAULT 0;
  DECLARE i INT DEFAULT 0;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 p_message = MESSAGE_TEXT;
    ROLLBACK;
    SET p_order_id = NULL;
    SET p_message = CONCAT('ERROR: ', LEFT(p_message, 110));
  END;

  SET p_order_id = NULL;
  START TRANSACTION;

  -- 0. Lock the buyer row first so two parallel checkouts by the SAME buyer on
  --    different tiers cannot both pass the 10-per-festival cap (rule 1). The
  --    web app's checkout takes the same lock (AI-audit finding, see docs/).
  --    Lock order everywhere is buyer -> festival/tier, so they cannot deadlock.
  SELECT user_id INTO v_used FROM Users WHERE user_id = p_buyer_id FOR UPDATE;
  SET v_used = 0;

  -- 1. Exclusive row locks on this tier and, through the JOIN, its festival row
  --    (concurrent buyers of this festival queue here).
  SELECT t.quota, t.max_per_order, t.festival_id, f.status
    INTO v_quota, v_max, v_festival, v_fstatus
    FROM TicketTiers t JOIN Festivals f ON f.festival_id = t.festival_id
   WHERE t.tier_id = p_tier_id
     FOR UPDATE;

  IF v_quota IS NULL THEN
    ROLLBACK; SET p_message = 'TIER_NOT_FOUND'; LEAVE proc;
  END IF;
  IF v_fstatus <> 'ON_SALE' THEN
    ROLLBACK; SET p_message = 'NOT_ON_SALE (rule 12)'; LEAVE proc;
  END IF;
  IF p_qty < 1 OR p_qty > v_max THEN
    ROLLBACK; SET p_message = CONCAT('QUANTITY_LIMIT: 1..', v_max, ' per order (rule 1)'); LEAVE proc;
  END IF;

  -- 2. Count while holding the lock: nobody can insert into this tier now.
  SELECT COUNT(*) INTO v_used FROM Tickets WHERE tier_id = p_tier_id AND status IN ('VALID','CHECKED_IN');
  IF v_used + p_qty > v_quota THEN
    ROLLBACK; SET p_message = 'SOLD_OUT (rule 2)'; LEAVE proc;
  END IF;

  SELECT COUNT(*) INTO v_held
    FROM Tickets tk JOIN Orders o ON o.order_id = tk.order_id
   WHERE o.buyer_id = p_buyer_id AND o.festival_id = v_festival
     AND o.status IN ('PENDING','PAID') AND tk.status IN ('VALID','CHECKED_IN');
  IF v_held + p_qty > 10 THEN
    ROLLBACK; SET p_message = 'BUYER_CAP: max 10 tickets per festival (rule 1)'; LEAVE proc;
  END IF;

  -- 3. Create the 10-minute hold and the tickets (triggers re-check age etc.).
  INSERT INTO Orders (buyer_id, festival_id, status, created_at, expires_at)
  VALUES (p_buyer_id, v_festival, 'PENDING', NOW(), NOW() + INTERVAL 10 MINUTE);
  SET p_order_id = LAST_INSERT_ID();
  WHILE i < p_qty DO
    INSERT INTO Tickets (ticket_id, order_id, tier_id, holder_id, qr_token)
    VALUES (UUID(), p_order_id, p_tier_id, p_buyer_id, SHA2(CONCAT(UUID(), RAND(), i), 256));
    SET i = i + 1;
  END WHILE;

  COMMIT;   -- releases the X-lock on the tier row
  SET p_message = 'OK';
END$$

DELIMITER ;

-- =====================================================================
-- Part 5: triggers (rules that span several rows or tables)
-- =====================================================================
DELIMITER $$

-- A role change must not break rows that depend on the old role
-- (festivals need an ORGANIZER, vendors need a VENDOR_MANAGER).
CREATE TRIGGER trg_users_bu BEFORE UPDATE ON Users
FOR EACH ROW
BEGIN
  DECLARE v_old VARCHAR(30);
  IF NEW.role_id <> OLD.role_id THEN
    SELECT role_name INTO v_old FROM Roles WHERE role_id = OLD.role_id;
    IF v_old = 'ORGANIZER' AND EXISTS (SELECT 1 FROM Festivals WHERE organizer_id = OLD.user_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This organizer still runs festivals; reassign them before changing the role';
    END IF;
    IF v_old = 'VENDOR_MANAGER' AND EXISTS (SELECT 1 FROM Vendors WHERE manager_id = OLD.user_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This vendor manager still manages vendors; reassign them before changing the role';
    END IF;
  END IF;
END$$

-- Festivals.organizer_id must hold the ORGANIZER role; new festivals start as DRAFT.
CREATE TRIGGER trg_festivals_bi BEFORE INSERT ON Festivals
FOR EACH ROW
BEGIN
  IF COALESCE(fn_user_role(NEW.organizer_id), '') <> 'ORGANIZER' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Festival organizer must have the ORGANIZER role';
  END IF;
  IF NEW.status <> 'DRAFT' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A new festival must start in DRAFT status (rule 12)';
  END IF;
END$$

-- Rule 12 state machine: DRAFT -> ON_SALE -> LIVE -> COMPLETED; any state but COMPLETED -> CANCELLED.
CREATE TRIGGER trg_festivals_bu BEFORE UPDATE ON Festivals
FOR EACH ROW
BEGIN
  DECLARE v_quota_sum BIGINT DEFAULT 0;
  DECLARE v_tiers INT DEFAULT 0;
  IF NEW.status <> OLD.status THEN
    IF NOT (
         (OLD.status = 'DRAFT'   AND NEW.status = 'ON_SALE')
      OR (OLD.status = 'ON_SALE' AND NEW.status = 'LIVE')
      OR (OLD.status = 'LIVE'    AND NEW.status = 'COMPLETED')
      OR (OLD.status NOT IN ('COMPLETED','CANCELLED') AND NEW.status = 'CANCELLED')
    ) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Illegal festival status transition (rule 12)';
    END IF;
    IF NEW.status = 'ON_SALE' THEN
      SELECT COUNT(*) INTO v_tiers FROM TicketTiers WHERE festival_id = NEW.festival_id;
      IF v_tiers = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A festival needs at least one ticket tier before going ON_SALE';
      END IF;
    END IF;
  END IF;
  IF NEW.organizer_id <> OLD.organizer_id AND COALESCE(fn_user_role(NEW.organizer_id), '') <> 'ORGANIZER' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Festival organizer must have the ORGANIZER role';
  END IF;
  IF NEW.daily_capacity <> OLD.daily_capacity THEN
    SELECT COALESCE(SUM(quota), 0) INTO v_quota_sum FROM TicketTiers WHERE festival_id = NEW.festival_id;
    IF v_quota_sum > NEW.daily_capacity THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Daily capacity cannot be lower than the sum of tier quotas (rule 2)';
    END IF;
  END IF;
END$$

-- Rule 2: the sum of tier quotas must fit the festival's daily capacity.
CREATE TRIGGER trg_tiers_bi BEFORE INSERT ON TicketTiers
FOR EACH ROW
BEGIN
  DECLARE v_cap INT UNSIGNED;
  DECLARE v_sum BIGINT DEFAULT 0;
  SELECT daily_capacity INTO v_cap FROM Festivals WHERE festival_id = NEW.festival_id;
  SELECT COALESCE(SUM(quota), 0) INTO v_sum FROM TicketTiers WHERE festival_id = NEW.festival_id;
  IF v_sum + NEW.quota > v_cap THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Total tier quotas would exceed the festival daily capacity (rule 2)';
  END IF;
END$$

-- Rule 12 price freeze + Rule 2 capacity and quota floor.
CREATE TRIGGER trg_tiers_bu BEFORE UPDATE ON TicketTiers
FOR EACH ROW
BEGIN
  DECLARE v_cap INT UNSIGNED;
  DECLARE v_sum BIGINT DEFAULT 0;
  DECLARE v_sold BIGINT DEFAULT 0;
  IF NEW.price <> OLD.price AND EXISTS (SELECT 1 FROM Tickets WHERE tier_id = OLD.tier_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Tier price is frozen once its first ticket is sold (rule 12)';
  END IF;
  IF NEW.quota <> OLD.quota THEN
    SELECT daily_capacity INTO v_cap FROM Festivals WHERE festival_id = NEW.festival_id;
    SELECT COALESCE(SUM(quota), 0) INTO v_sum FROM TicketTiers
     WHERE festival_id = NEW.festival_id AND tier_id <> OLD.tier_id;
    IF v_sum + NEW.quota > v_cap THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Total tier quotas would exceed the festival daily capacity (rule 2)';
    END IF;
    SELECT COUNT(*) INTO v_sold FROM Tickets WHERE tier_id = OLD.tier_id AND status IN ('VALID','CHECKED_IN');
    IF NEW.quota < v_sold THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Quota cannot be lower than the number of tickets already issued (rule 2)';
    END IF;
  END IF;
END$$

-- Rules 12, 4 and 1 at ticket issue time; also keeps Orders.festival_id consistent.
CREATE TRIGGER trg_tickets_bi BEFORE INSERT ON Tickets
FOR EACH ROW
BEGIN
  DECLARE v_fest_status VARCHAR(20);
  DECLARE v_start DATE;
  DECLARE v_min_age TINYINT UNSIGNED;
  DECLARE v_tier_fest BIGINT UNSIGNED;
  DECLARE v_order_fest BIGINT UNSIGNED;
  DECLARE v_buyer BIGINT UNSIGNED;
  DECLARE v_dob DATE;
  DECLARE v_holder_status VARCHAR(20);
  DECLARE v_held INT DEFAULT 0;

  SELECT f.status, f.start_date, f.min_age, f.festival_id
    INTO v_fest_status, v_start, v_min_age, v_tier_fest
    FROM TicketTiers t JOIN Festivals f ON f.festival_id = t.festival_id
   WHERE t.tier_id = NEW.tier_id;
  SELECT festival_id, buyer_id INTO v_order_fest, v_buyer FROM Orders WHERE order_id = NEW.order_id;

  IF v_order_fest <> v_tier_fest THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket tier does not belong to the order festival';
  END IF;
  IF v_fest_status <> 'ON_SALE' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Tickets can only be sold while the festival is ON_SALE (rule 12)';
  END IF;

  SELECT date_of_birth, account_status INTO v_dob, v_holder_status FROM Users WHERE user_id = NEW.holder_id;
  IF v_holder_status <> 'ACTIVE' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket holder account is not active';
  END IF;
  IF TIMESTAMPDIFF(YEAR, v_dob, v_start) < v_min_age THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket holder is under the festival minimum age (rule 4)';
  END IF;

  SELECT COUNT(*) INTO v_held
    FROM Tickets tk JOIN Orders o ON o.order_id = tk.order_id
   WHERE o.buyer_id = v_buyer AND o.festival_id = v_order_fest
     AND o.status IN ('PENDING','PAID') AND tk.status IN ('VALID','CHECKED_IN');
  IF v_held >= 10 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A buyer may hold at most 10 tickets per festival (rule 1)';
  END IF;
END$$

-- Rule 4 on holder change, Rule 5 new QR on transfer, terminal ticket states.
CREATE TRIGGER trg_tickets_bu BEFORE UPDATE ON Tickets
FOR EACH ROW
BEGIN
  DECLARE v_start DATE;
  DECLARE v_min_age TINYINT UNSIGNED;
  DECLARE v_dob DATE;
  DECLARE v_holder_status VARCHAR(20);
  IF OLD.status IN ('REFUNDED','VOID') AND NEW.status <> OLD.status THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Refunded or void tickets cannot change status';
  END IF;
  IF NEW.holder_id <> OLD.holder_id THEN
    SELECT f.start_date, f.min_age INTO v_start, v_min_age
      FROM TicketTiers t JOIN Festivals f ON f.festival_id = t.festival_id
     WHERE t.tier_id = NEW.tier_id;
    SELECT date_of_birth, account_status INTO v_dob, v_holder_status FROM Users WHERE user_id = NEW.holder_id;
    IF v_holder_status <> 'ACTIVE' THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'New ticket holder account is not active';
    END IF;
    IF TIMESTAMPDIFF(YEAR, v_dob, v_start) < v_min_age THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'New ticket holder is under the festival minimum age (rule 4)';
    END IF;
    IF NEW.qr_token = OLD.qr_token THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The QR token must be regenerated when the holder changes (rule 5)';
    END IF;
  END IF;
END$$

-- Rule 5: VALID ticket of a PAID order, by the current holder, not later than 48 h before start.
CREATE TRIGGER trg_transfers_bi BEFORE INSERT ON TicketTransfers
FOR EACH ROW
BEGIN
  DECLARE v_status VARCHAR(20);
  DECLARE v_holder BIGINT UNSIGNED;
  DECLARE v_start DATE;
  DECLARE v_order_status VARCHAR(20);
  SELECT tk.status, tk.holder_id, f.start_date, o.status
    INTO v_status, v_holder, v_start, v_order_status
    FROM Tickets tk
    JOIN TicketTiers t ON t.tier_id = tk.tier_id
    JOIN Festivals f   ON f.festival_id = t.festival_id
    JOIN Orders o      ON o.order_id = tk.order_id
   WHERE tk.ticket_id = NEW.ticket_id;
  IF v_status <> 'VALID' OR v_order_status <> 'PAID' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only VALID tickets of a PAID order can be transferred (rule 5)';
  END IF;
  IF v_holder <> NEW.from_user_id THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only the current holder can transfer a ticket';
  END IF;
  IF NOW() > TIMESTAMP(v_start) - INTERVAL 48 HOUR THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Transfers close 48 hours before the festival starts (rule 5)';
  END IF;
END$$

-- Transfers are immutable history.
CREATE TRIGGER trg_transfers_bu BEFORE UPDATE ON TicketTransfers
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket transfers are immutable history';
END$$

-- Vendors.manager_id must hold the VENDOR_MANAGER role.
CREATE TRIGGER trg_vendors_bi BEFORE INSERT ON Vendors
FOR EACH ROW
BEGIN
  IF COALESCE(fn_user_role(NEW.manager_id), '') <> 'VENDOR_MANAGER' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Vendor manager must have the VENDOR_MANAGER role';
  END IF;
END$$

-- Rule 9 at application time (Lab 2 gap N5: the rule says "submit").
CREATE TRIGGER trg_alloc_bi BEFORE INSERT ON StallAllocations
FOR EACH ROW
BEGIN
  DECLARE v_vstatus VARCHAR(20);
  DECLARE v_cat VARCHAR(20);
  DECLARE v_lic DATE;
  DECLARE v_hyg DATE;
  DECLARE v_end DATE;
  DECLARE v_fstatus VARCHAR(20);
  SELECT status, category, license_expiry, hygiene_cert_expiry
    INTO v_vstatus, v_cat, v_lic, v_hyg FROM Vendors WHERE vendor_id = NEW.vendor_id;
  SELECT f.end_date, f.status INTO v_end, v_fstatus
    FROM Stalls s JOIN Festivals f ON f.festival_id = s.festival_id WHERE s.stall_id = NEW.stall_id;
  IF NEW.status <> 'APPLIED' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A new stall allocation must start as APPLIED';
  END IF;
  IF v_fstatus IN ('COMPLETED','CANCELLED') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This festival no longer accepts stall applications';
  END IF;
  IF v_vstatus <> 'ACTIVE' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only ACTIVE vendors can apply for stalls (rule 9)';
  END IF;
  IF v_lic < v_end THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Business license expires before the festival ends (rule 9)';
  END IF;
  IF v_cat IN ('FOOD','BEVERAGE') AND (v_hyg IS NULL OR v_hyg < v_end) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Hygiene certificate must be valid through the festival end date (rule 9)';
  END IF;
END$$

-- Rules 9, 10, 11 at review time + allocation lifecycle; stamps cancelled_at.
CREATE TRIGGER trg_alloc_bu BEFORE UPDATE ON StallAllocations
FOR EACH ROW
BEGIN
  DECLARE v_vstatus VARCHAR(20);
  DECLARE v_cat VARCHAR(20);
  DECLARE v_lic DATE;
  DECLARE v_hyg DATE;
  DECLARE v_end DATE;
  DECLARE v_fest BIGINT UNSIGNED;
  DECLARE v_approved INT DEFAULT 0;
  IF NEW.status <> OLD.status THEN
    IF NOT (
         (OLD.status = 'APPLIED'  AND NEW.status IN ('APPROVED','REJECTED','CANCELLED'))
      OR (OLD.status = 'APPROVED' AND NEW.status = 'CANCELLED')
    ) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Illegal stall allocation status transition';
    END IF;
    IF NEW.status = 'CANCELLED' AND NEW.cancelled_at IS NULL THEN
      SET NEW.cancelled_at = NOW();
    END IF;
  END IF;
  IF NEW.status = 'APPROVED' AND OLD.status <> 'APPROVED' THEN
    SELECT status, category, license_expiry, hygiene_cert_expiry
      INTO v_vstatus, v_cat, v_lic, v_hyg FROM Vendors WHERE vendor_id = NEW.vendor_id;
    SELECT f.end_date, f.festival_id INTO v_end, v_fest
      FROM Stalls s JOIN Festivals f ON f.festival_id = s.festival_id WHERE s.stall_id = NEW.stall_id;
    IF v_vstatus <> 'ACTIVE' THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Vendor is not ACTIVE (rule 9)';
    END IF;
    IF v_lic < v_end THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Business license expires before the festival ends (rule 9)';
    END IF;
    IF v_cat IN ('FOOD','BEVERAGE') AND (v_hyg IS NULL OR v_hyg < v_end) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Hygiene certificate must be valid through the festival end date (rule 9)';
    END IF;
    SELECT COUNT(*) INTO v_approved
      FROM StallAllocations a JOIN Stalls s ON s.stall_id = a.stall_id
     WHERE a.vendor_id = NEW.vendor_id AND s.festival_id = v_fest
       AND a.status = 'APPROVED' AND a.allocation_id <> NEW.allocation_id;
    IF v_approved >= 2 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A vendor can have at most 2 approved stalls per festival (rule 10)';
    END IF;
    IF NEW.approved_at IS NULL THEN
      SET NEW.approved_at = NOW();
    END IF;
  END IF;
END$$

-- Rule 13: refunds can never exceed captured charges.
CREATE TRIGGER trg_payments_bi BEFORE INSERT ON Payments
FOR EACH ROW
BEGIN
  DECLARE v_charged DECIMAL(12,2) DEFAULT 0;
  DECLARE v_refunded DECIMAL(12,2) DEFAULT 0;
  IF NEW.payment_type = 'REFUND' AND NEW.status = 'CAPTURED' THEN
    IF NEW.order_id IS NOT NULL THEN
      SELECT COALESCE(SUM(CASE WHEN payment_type = 'CHARGE' THEN amount END), 0),
             COALESCE(SUM(CASE WHEN payment_type = 'REFUND' THEN amount END), 0)
        INTO v_charged, v_refunded
        FROM Payments WHERE order_id = NEW.order_id AND status = 'CAPTURED';
    ELSE
      SELECT COALESCE(SUM(CASE WHEN payment_type = 'CHARGE' THEN amount END), 0),
             COALESCE(SUM(CASE WHEN payment_type = 'REFUND' THEN amount END), 0)
        INTO v_charged, v_refunded
        FROM Payments WHERE allocation_id = NEW.allocation_id AND status = 'CAPTURED';
    END IF;
    IF v_refunded + NEW.amount > v_charged THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Total refunds may never exceed total captured charges (rule 13)';
    END IF;
  END IF;
END$$

-- Ledger rows are immutable: only AUTHORIZED -> CAPTURED / FAILED is allowed.
CREATE TRIGGER trg_payments_bu BEFORE UPDATE ON Payments
FOR EACH ROW
BEGIN
  IF NOT (OLD.status = 'AUTHORIZED' AND NEW.status IN ('CAPTURED','FAILED')
          AND NEW.amount = OLD.amount AND NEW.payment_type = OLD.payment_type
          AND NEW.order_id <=> OLD.order_id AND NEW.allocation_id <=> OLD.allocation_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payments are an immutable ledger; corrections are new rows (rule 13)';
  END IF;
END$$

-- Legal documents: number fields never change; only ISSUED -> CANCELLED.
CREATE TRIGGER trg_invoices_bu BEFORE UPDATE ON Invoices
FOR EACH ROW
BEGIN
  IF NEW.series_code <> OLD.series_code OR NEW.fiscal_year <> OLD.fiscal_year
     OR NEW.sequence_no <> OLD.sequence_no OR NEW.payment_id <> OLD.payment_id
     OR NEW.issued_at <> OLD.issued_at THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A legal document number can never be changed or reused';
  END IF;
  IF OLD.status = 'CANCELLED' AND NEW.status <> 'CANCELLED' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A cancelled legal document cannot be reinstated';
  END IF;
  IF NEW.status = 'CANCELLED' AND OLD.status = 'ISSUED' AND NEW.cancelled_at IS NULL THEN
    SET NEW.cancelled_at = NOW();
  END IF;
END$$

CREATE TRIGGER trg_invoices_bd BEFORE DELETE ON Invoices
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Legal documents are never deleted; cancel them instead (gapless numbering)';
END$$

-- Counters only move forward by exactly one (no manual jumps, no rewinds).
CREATE TRIGGER trg_docseq_bu BEFORE UPDATE ON DocumentSequences
FOR EACH ROW
BEGIN
  IF NEW.last_number <> OLD.last_number + 1 OR NEW.series_code <> OLD.series_code OR NEW.fiscal_year <> OLD.fiscal_year THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Document counters may only advance by one';
  END IF;
END$$

-- Gate scans must be recorded by GATE_STAFF; the log is append-only.
CREATE TRIGGER trg_scans_bi BEFORE INSERT ON GateScans
FOR EACH ROW
BEGIN
  IF COALESCE(fn_user_role(NEW.staff_id), '') <> 'GATE_STAFF' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only GATE_STAFF users can record gate scans';
  END IF;
END$$

CREATE TRIGGER trg_scans_bu BEFORE UPDATE ON GateScans
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Gate scans are an append-only audit log';
END$$

DELIMITER ;

-- =====================================================================
-- Part 6: views. Steve Conger rule: totals, taxes, balances, availability
-- and penalties are computed on read from base facts, never stored.
-- =====================================================================

-- V1 Festival with its venue and organizer (read model for the API).
CREATE VIEW v_festival_details AS
SELECT f.festival_id, f.organizer_id, f.venue_id, f.name, v.venue_name, v.city,
       f.start_date, f.end_date, f.daily_capacity, f.min_age, f.status,
       u.full_name AS organizer_name
  FROM Festivals f
  JOIN Venues v ON v.venue_id = f.venue_id
  JOIN Users u  ON u.user_id = f.organizer_id;

-- V2 Users with their role name (read model; no password hash).
CREATE VIEW v_users AS
SELECT u.user_id, u.email, u.full_name, u.phone, u.date_of_birth, r.role_name AS role, u.role_id,
       u.account_status, u.created_at
  FROM Users u JOIN Roles r ON r.role_id = u.role_id;

-- V3 Tickets sold and remaining quota per tier (Rule 2).
CREATE VIEW v_tier_availability AS
SELECT t.tier_id, t.festival_id, t.tier_name, t.price, t.quota, t.max_per_order,
       t.sale_start, t.sale_end,
       COUNT(CASE WHEN tk.status IN ('VALID','CHECKED_IN') THEN 1 END) AS sold,
       t.quota - COUNT(CASE WHEN tk.status IN ('VALID','CHECKED_IN') THEN 1 END) AS remaining
  FROM TicketTiers t
  LEFT JOIN Tickets tk ON tk.tier_id = t.tier_id
 GROUP BY t.tier_id, t.festival_id, t.tier_name, t.price, t.quota, t.max_per_order, t.sale_start, t.sale_end;

-- V4 Order totals, VAT split and outstanding balance (prices are VAT-inclusive, 20 % KDV).
CREATE VIEW v_order_totals AS
SELECT o.order_id, o.buyer_id, o.festival_id, o.status, o.created_at, o.expires_at, o.paid_at,
       COALESCE(tk.ticket_count, 0)                                          AS ticket_count,
       COALESCE(tk.gross, 0)                                                 AS total_amount,
       ROUND(COALESCE(tk.gross, 0) / 1.20, 2)                                AS net_amount,
       COALESCE(tk.gross, 0) - ROUND(COALESCE(tk.gross, 0) / 1.20, 2)        AS vat_amount,
       COALESCE(p.captured, 0)                                               AS captured_amount,
       COALESCE(p.refunded, 0)                                               AS refunded_amount,
       CASE WHEN o.status = 'PENDING' THEN GREATEST(COALESCE(tk.gross, 0) - COALESCE(p.captured, 0), 0)
            ELSE 0 END                                                       AS outstanding_amount
  FROM Orders o
  LEFT JOIN (SELECT tk.order_id, COUNT(*) AS ticket_count, SUM(t.price) AS gross
               FROM Tickets tk JOIN TicketTiers t ON t.tier_id = tk.tier_id
              GROUP BY tk.order_id) tk ON tk.order_id = o.order_id
  LEFT JOIN (SELECT order_id,
                    SUM(CASE WHEN payment_type = 'CHARGE' THEN amount ELSE 0 END) AS captured,
                    SUM(CASE WHEN payment_type = 'REFUND' THEN amount ELSE 0 END) AS refunded
               FROM Payments WHERE status = 'CAPTURED' AND order_id IS NOT NULL
              GROUP BY order_id) p ON p.order_id = o.order_id;

-- V5 Rule 6 refund quote per ticket, computed for today.
CREATE VIEW v_ticket_refund_quote AS
SELECT tk.ticket_id, tk.order_id, tk.status AS ticket_status, o.status AS order_status,
       f.festival_id, f.start_date, t.price,
       DATEDIFF(f.start_date, CURDATE())                                 AS days_before_start,
       fn_refund_rate(DATEDIFF(f.start_date, CURDATE()))                 AS refund_rate,
       ROUND(t.price * fn_refund_rate(DATEDIFF(f.start_date, CURDATE())), 2) AS refund_amount,
       (tk.status = 'VALID' AND o.status = 'PAID' AND DATEDIFF(f.start_date, CURDATE()) >= 7) AS refundable
  FROM Tickets tk
  JOIN Orders o      ON o.order_id = tk.order_id
  JOIN TicketTiers t ON t.tier_id = tk.tier_id
  JOIN Festivals f   ON f.festival_id = t.festival_id;

-- V6 Latest accepted scan per ticket (Rule 8 anti-passback state).
CREATE VIEW v_ticket_last_scan AS
SELECT gs.ticket_id, gs.direction, gs.gate_code, gs.scanned_at
  FROM GateScans gs
 WHERE gs.result = 'ACCEPTED'
   AND gs.scan_id = (SELECT MAX(g2.scan_id) FROM GateScans g2
                      WHERE g2.ticket_id = gs.ticket_id AND g2.result = 'ACCEPTED');

-- V7 Festival KPIs for dashboards (revenue = captured charges minus refunds).
CREATE VIEW v_festival_stats AS
SELECT f.festival_id, f.name, f.status, f.start_date, f.end_date, f.daily_capacity, f.organizer_id,
       v.venue_name, v.city,
       (SELECT COALESCE(SUM(quota), 0) FROM TicketTiers WHERE festival_id = f.festival_id) AS total_quota,
       (SELECT COUNT(*) FROM Tickets tk JOIN TicketTiers t ON t.tier_id = tk.tier_id
         JOIN Orders o ON o.order_id = tk.order_id
         WHERE t.festival_id = f.festival_id AND o.status = 'PAID'
           AND tk.status IN ('VALID','CHECKED_IN')) AS tickets_sold,
       (SELECT COUNT(*) FROM Tickets tk JOIN TicketTiers t ON t.tier_id = tk.tier_id
         WHERE t.festival_id = f.festival_id AND tk.status = 'CHECKED_IN') AS checked_in,
       (SELECT COALESCE(SUM(CASE WHEN p.payment_type = 'CHARGE' THEN p.amount ELSE -p.amount END), 0)
          FROM Payments p JOIN Orders o ON o.order_id = p.order_id
         WHERE o.festival_id = f.festival_id AND p.status = 'CAPTURED') AS ticket_revenue,
       (SELECT COALESCE(SUM(CASE WHEN p.payment_type = 'CHARGE' THEN p.amount ELSE -p.amount END), 0)
          FROM Payments p JOIN StallAllocations a ON a.allocation_id = p.allocation_id
          JOIN Stalls s ON s.stall_id = a.stall_id
         WHERE s.festival_id = f.festival_id AND p.status = 'CAPTURED') AS stall_revenue,
       (SELECT COUNT(*) FROM Stalls WHERE festival_id = f.festival_id) AS stall_count,
       (SELECT COUNT(*) FROM StallAllocations a JOIN Stalls s ON s.stall_id = a.stall_id
         WHERE s.festival_id = f.festival_id AND a.status = 'APPROVED') AS stalls_allocated
  FROM Festivals f JOIN Venues v ON v.venue_id = f.venue_id;

-- V8 Stall fee balance, 7-day deadline, overdue days and late-cancel penalty (Rule 11).
CREATE VIEW v_allocation_balance AS
SELECT a.allocation_id, a.vendor_id, a.stall_id, a.status, a.agreed_fee, a.approved_at, a.cancelled_at,
       a.approved_at + INTERVAL 7 DAY AS fee_due_at,
       COALESCE(p.paid, 0)     AS paid_amount,
       COALESCE(p.refunded, 0) AS refunded_amount,
       CASE WHEN a.status = 'APPROVED' THEN GREATEST(a.agreed_fee - COALESCE(p.paid, 0), 0) ELSE 0 END AS outstanding_fee,
       CASE WHEN a.status = 'APPROVED' AND COALESCE(p.paid, 0) < a.agreed_fee
                 AND NOW() > a.approved_at + INTERVAL 7 DAY
            THEN DATEDIFF(NOW(), a.approved_at + INTERVAL 7 DAY) ELSE 0 END AS days_overdue,
       DATEDIFF(f.start_date, CURDATE()) AS days_before_start,
       CASE WHEN a.status = 'APPROVED' AND DATEDIFF(f.start_date, CURDATE()) < 21
            THEN ROUND(COALESCE(p.paid, 0) * 0.50, 2) ELSE 0 END AS late_cancel_penalty
  FROM StallAllocations a
  JOIN Stalls s    ON s.stall_id = a.stall_id
  JOIN Festivals f ON f.festival_id = s.festival_id
  LEFT JOIN (SELECT allocation_id,
                    SUM(CASE WHEN payment_type = 'CHARGE' THEN amount ELSE 0 END) AS paid,
                    SUM(CASE WHEN payment_type = 'REFUND' THEN amount ELSE 0 END) AS refunded
               FROM Payments WHERE status = 'CAPTURED' AND allocation_id IS NOT NULL
              GROUP BY allocation_id) p ON p.allocation_id = a.allocation_id;

-- V9 Daily revenue (ticket and stall), net of refunds, for the dashboard chart.
CREATE VIEW v_daily_revenue AS
SELECT DATE(p.processed_at) AS sale_date,
       SUM(CASE WHEN p.order_id IS NOT NULL AND p.payment_type = 'CHARGE' THEN p.amount ELSE 0 END) AS ticket_gross,
       SUM(CASE WHEN p.order_id IS NOT NULL AND p.payment_type = 'REFUND' THEN p.amount ELSE 0 END) AS ticket_refunds,
       SUM(CASE WHEN p.allocation_id IS NOT NULL THEN IF(p.payment_type = 'CHARGE', p.amount, -p.amount) ELSE 0 END) AS stall_net,
       SUM(IF(p.payment_type = 'CHARGE', p.amount, -p.amount)) AS net_revenue
  FROM Payments p
 WHERE p.status = 'CAPTURED'
 GROUP BY DATE(p.processed_at);

-- V10 KVKK: masked user directory for reports, support and auditors.
CREATE VIEW v_users_masked AS
SELECT u.user_id, r.role_name AS role, fn_mask_email(u.email) AS email_masked,
       CONCAT(LEFT(u.full_name, 1), '. ', SUBSTRING_INDEX(u.full_name, ' ', -1)) AS name_masked,
       fn_mask_tail(u.phone, 2) AS phone_masked,
       YEAR(u.date_of_birth) AS birth_year, u.account_status
  FROM Users u JOIN Roles r ON r.role_id = u.role_id;

-- V11 KVKK / PCI: masked payment ledger (card shown as **** **** **** 1234).
CREATE VIEW v_payments_masked AS
SELECT p.payment_id, p.order_id, p.allocation_id, p.payment_type, p.amount, p.currency, p.method,
       CASE WHEN p.card_last4 IS NULL THEN NULL ELSE CONCAT('**** **** **** ', p.card_last4) END AS card_masked,
       fn_mask_tail(p.provider_ref, 6) AS provider_ref_masked, p.status, p.processed_at
  FROM Payments p;

-- V12 KVKK: masked vendor register (tax number shown as ******7890).
CREATE VIEW v_vendors_masked AS
SELECT v.vendor_id, v.legal_name, fn_mask_tail(v.tax_number, 4) AS tax_number_masked, v.category,
       v.license_expiry, v.hygiene_cert_expiry, v.status
  FROM Vendors v;

-- V13 Legal document register with formatted number.
CREATE VIEW v_invoice_register AS
SELECT i.invoice_id, CONCAT(i.series_code, '-', i.fiscal_year, '-', LPAD(i.sequence_no, 6, '0')) AS document_no,
       i.series_code, i.fiscal_year, i.sequence_no,
       IF(i.series_code = 'FPI', 'INVOICE', 'CREDIT_NOTE') AS document_type,
       i.status, i.issued_at, i.cancelled_at, i.cancel_reason,
       p.payment_id, p.payment_type, p.amount, p.currency,
       ROUND(p.amount / 1.20, 2) AS net_amount, p.amount - ROUND(p.amount / 1.20, 2) AS vat_amount,
       p.order_id, p.allocation_id
  FROM Invoices i JOIN Payments p ON p.payment_id = i.payment_id;

-- V14 Gap audit: one row per series/year; gaps must always be 0.
CREATE VIEW v_invoice_gap_audit AS
SELECT s.series_code, s.fiscal_year, s.last_number,
       COUNT(i.invoice_id) AS documents,
       COALESCE(MIN(i.sequence_no), 0) AS first_no, COALESCE(MAX(i.sequence_no), 0) AS max_no,
       s.last_number - COUNT(i.invoice_id) AS gaps
  FROM DocumentSequences s
  LEFT JOIN Invoices i ON i.series_code = s.series_code AND i.fiscal_year = s.fiscal_year
 GROUP BY s.series_code, s.fiscal_year, s.last_number;

-- End of 01_schema_ddl.sql
