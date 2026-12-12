# FestPass: technical Q&A bank (every member must know every answer)

The answers are short on purpose: say them in your own words. File and object names are real; open them if asked.

## A. Tables, keys and relationships

1. **How many tables, and which are new in Lab 3?** 15. New: Roles, Venues, DocumentSequences and Invoices. The other 11 are from Lab 1.
2. **Why surrogate keys?** Natural keys change (emails, names). A `BIGINT UNSIGNED AUTO_INCREMENT` key never changes, is small and makes FKs cheap. Tickets use a UUID `CHAR(36)` so ticket IDs cannot be enumerated.
3. **What is a candidate key? Name one that is not the PK.** A minimal set of attributes that uniquely identifies a row. Users.email; Tickets.qr_token; (festival_id, tier_name) in TicketTiers; (series_code, fiscal_year, sequence_no) in Invoices.
4. **Why is Roles linked by a FK and not a junction table?** Each user has exactly one role (single logon, one role per account in Lab 1). One role has many users, so the relationship is 1:N, and the FK goes on the many side (Users.role_id). A User_Roles junction would model M:N, which no rule allows.
5. **What happens if I delete a role that users have?** `fk_users_role` is ON DELETE RESTRICT, so MySQL refuses with error 1451. The app shows "Cannot delete…".
6. **Where is the many-to-many, and how is it resolved?** Vendors ↔ Stalls, through the junction StallAllocations (own PK allocation_id, FKs vendor_id and stall_id, plus attributes status, agreed_fee and dates).
7. **Why does StallAllocations have its own PK instead of (vendor_id, stall_id)?** A vendor can apply to the same stall again after a rejection or cancellation, so the pair is not unique. Each application is a separate fact.
8. **How do you allow many applications but only one APPROVED per stall?** The generated column `approved_marker` is 1 when APPROVED and NULL otherwise, and `UNIQUE(stall_id, approved_marker)` lets the NULLs repeat but allows only one 1.
9. **What is a weak entity in your model?** Stalls. A stall code like "F-12" only means something inside one festival (UNIQUE(festival_id, stall_code), ON DELETE CASCADE from Festivals).
10. **Explain the exclusive arc in Payments.** A payment belongs to an order OR a stall allocation, never both: `CHECK ((order_id IS NULL) <> (allocation_id IS NULL))`.
11. **Why are some FKs ON UPDATE RESTRICT instead of CASCADE?** MySQL does not allow a CHECK constraint on a column whose FK uses CASCADE or SET NULL. Payments.order_id and allocation_id and TicketTransfers.from/to_user_id are in CHECKs. Surrogate keys never change anyway.
12. **Where do you use CASCADE, SET NULL and RESTRICT, and why?** RESTRICT wherever history or money exists. CASCADE for existence-dependent children with no history (Festivals→Stalls, Orders→Tickets; an order with payments can never be deleted because Payments→Orders is RESTRICT). SET NULL for the optional reviewer of an allocation.
13. **Optional vs mandatory participation, with an example.** Tickets.holder_id is NOT NULL, so a ticket must have a holder (mandatory). StallAllocations.reviewed_by is NULL until reviewed (optional). A user need not have any orders (parent side optional, 0..N).
14. **What does TicketTransfers.ticket_id UNIQUE do to the cardinality?** It turns 1:N into 1:0..1: a ticket can be transferred at most once (BR-05).
15. **Why is Orders.festival_id stored if tickets already know their festival?** The buyer cap needs an indexed (buyer_id, festival_id, status) lookup, and an order exists before its tickets. `trg_tickets_bi` ensures the tier belongs to the order's festival, so the two paths cannot disagree.

## B. Crow's Foot ERD

16. **Read the symbols.** `||` exactly one, `|o` zero or one, `o{` zero or many, `|{` one or many. The symbol next to an entity tells how many of *that* entity relate to one of the other.
17. **How do you know the ERD matches the database?** It is generated from `information_schema` after running the DDL (`docs/erd/`), so every table, column, type, PK/FK and nullability comes from the live server.
18. **Why does Payments show `|o` towards Orders?** Payments.order_id is nullable (the exclusive arc), so a payment has zero or one order.

## C. Normalization

19. **Define 1NF, 2NF, 3NF and BCNF.** 1NF: atomic values, no repeating groups. 2NF: 1NF and no non-prime attribute depends on part of a candidate key. 3NF: for every FD X → A, X is a superkey or A is prime. BCNF: for every FD X → A, X is a superkey.
20. **What is a functional dependency?** X → Y means that rows with the same X always have the same Y. Example: user_id → email.
21. **Show the transitive dependency you removed.** festival_id → venue_name → city in Lab 1 Festivals. Fixed with Venues(venue_id, venue_name, city).
22. **Was Lab 1's Users table really not in 3NF?** With only an ENUM role it was in BCNF. The problem appears when the role gets attributes: user_id → role → role_description is transitive. The ENUM also caused insertion and deletion anomalies at schema level (a new role needs ALTER TABLE; the last auditor's deletion would remove the role's meaning). Hence Roles.
23. **Give an update, insertion and deletion anomaly.** Update: the venue name stored in two Ankara Rock Nights editions changes in one but not the other. Insertion: you cannot record Bursa Kultur Park until a festival is planned there. Deletion: deleting the only festival at a venue deletes the venue.
24. **Is the decomposition lossless? How do you know?** The common attribute (venue_id, role_id) is a key of one of the two relations, so the natural join gives back exactly the original rows.
25. **Which table is in 3NF but not BCNF, and why is that acceptable?** Invoices: issued_at → fiscal_year, and issued_at is not a key. But fiscal_year is prime (part of the legal number key), so 3NF holds. The legal number must be stored, so we pin the dependency with `CHECK (fiscal_year = YEAR(issued_at))` instead of decomposing.
26. **approved_marker depends on status: isn't that a 3NF violation?** Technically status → approved_marker is transitive, but the column is generated by MySQL and cannot be written, so no anomaly is possible. It exists only to support the partial-uniqueness index (like a functional index).
27. **Is agreed_fee redundant with Stalls.base_fee?** No. It is the negotiated price for that application and may differ from the list price; it is a historical fact.

## D. Views (Steve Conger)

28. **What is the Conger rule?** Do not store values that can be computed. Compute them in views so they never drift.
29. **Name three views and what they compute.** v_order_totals (gross, net, 20 % VAT, captured, refunded, outstanding); v_allocation_balance (fee due date, outstanding fee, days overdue, late-cancel penalty); v_tier_availability (sold, remaining).
30. **How do you compute VAT if prices include VAT?** net = ROUND(gross / 1.20, 2), vat = gross − net.
31. **Why is DocumentSequences.last_number stored? Isn't it a calculated value?** It is the lock object for gapless numbering, not a report figure. `v_invoice_gap_audit` proves that it equals COUNT(invoices).

## E. SQL: joins, CTEs, window functions, indexes

32. **INNER vs LEFT JOIN, an example from your views.** v_tier_availability uses LEFT JOIN Tickets so tiers with zero sales still appear, with sold = 0.
33. **WHERE vs HAVING.** WHERE filters rows before grouping; HAVING filters groups after aggregation. Q2 uses HAVING for sell-through ≥ 1 %, Q5 for approved ≥ 1.
34. **What is a CTE? A recursive one?** A named subquery (`WITH x AS (…)`). A recursive CTE refers to itself. Q8 generates the numbers 1..N to find missing invoice numbers.
35. **RANK vs DENSE_RANK vs ROW_NUMBER.** For ties: RANK skips numbers (1, 1, 3), DENSE_RANK does not (1, 1, 2), ROW_NUMBER always gives unique numbers (1, 2, 3). Q3 uses ROW_NUMBER for "top 3" so ties do not return 4 rows.
36. **Explain `AVG(revenue) OVER (PARTITION BY festival_id ORDER BY sale_day ROWS BETWEEN 6 PRECEDING AND CURRENT ROW)`.** A 7-day moving average per festival (Q4).
37. **What does LAG do?** It returns the previous row's value in the window (Q4 day-over-day change; Q8b checks the previous invoice number).
38. **What does NTILE(4) do in Q7?** It splits buyers into 4 spend quartiles.
39. **Why did Q1 use two CTEs instead of one join?** Joining orders and allocations to festivals multiplies rows (fan-out), and the sums would be wrong. Aggregating each stream first avoids that.
40. **Which indexes matter most and why?** Orders(buyer_id, festival_id, status) for the buyer cap; Tickets(tier_id, status) for sold counts; GateScans(ticket_id, scanned_at) for the last scan; Orders(status, expires_at) for the expiry job. InnoDB also needs an index on every FK.

## F. InnoDB, transactions, locking, race conditions

41. **Why InnoDB?** Transactions (ACID), row-level locking, foreign keys and crash recovery. MyISAM has none of these.
42. **What is a race condition here?** Two buyers check "1 left" at the same time, both insert, and the tier is oversold.
43. **How does SELECT … FOR UPDATE fix it?** It takes an exclusive lock on the tier row. The second transaction waits until the first commits, then re-counts, sees the tier full and rolls back.
44. **Why must the count run after the lock?** Under REPEATABLE READ a plain SELECT reads a snapshot. Taken after the lock wait, the read sees the committed insert.
45. **What isolation level does MySQL use by default?** REPEATABLE READ.
46. **How did you test it?** 20 threads call `sp_purchase_tickets` for the last ticket at once: 1 OK, 19 SOLD_OUT. The two-tab Workbench script was replayed with two real sessions (`docs/evidence/04_concurrency_demo_run.txt`).
47. **What race did the AI audit find?** One buyer, two parallel checkouts for different tiers: each locks a different tier row, so both pass the 10-ticket cap (the test showed 11). Fix: lock the buyer's Users row first.
48. **Can locks deadlock? What do you do?** Yes, if two transactions take locks in opposite order. We use one order everywhere (buyer → festival/tier → …). MySQL detects deadlocks (1213) and rolls one back, and the app returns "busy, try again". We met a real one: INSERT IGNORE (shared lock) followed by FOR UPDATE caused S→X upgrade deadlocks in invoice numbering. The fix was to lock exclusively first.
49. **What does SKIP LOCKED do in the expiry job?** It skips orders currently locked by a payment, so the job does not wait for or fight with checkouts.
50. **COMMIT vs ROLLBACK in sp_purchase_tickets?** Every failure path rolls back before leaving. An EXIT HANDLER for SQLEXCEPTION rolls back on any trigger or constraint error. Only the success path commits.

## G. Triggers and constraints

51. **CHECK vs trigger: when do you use which?** A CHECK sees one row (e.g. price ≥ 0). A trigger can read other rows and tables (e.g. Σ quotas ≤ capacity, age on start date, the refund ceiling).
52. **Give three triggers and their rule.** trg_tiers_bu (price frozen after the first sale; quotas ≤ capacity); trg_transfers_bi (VALID, current holder, ≥ 48 h before start); trg_payments_bi (refunds ≤ captured charges).
53. **How does a trigger reject an action?** `SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '…'` raises MySQL error 1644, and the app shows the message.
54. **How is the festival state machine enforced?** trg_festivals_bu allows only DRAFT→ON_SALE→LIVE→COMPLETED, or any state except COMPLETED → CANCELLED.

## H. MySQL errors and CRUD

55. **What are 1062, 1451 and 1452?** 1062: duplicate value for a UNIQUE/PK. 1451: cannot delete or update a parent row that children reference. 1452: cannot insert or update a child row whose FK value does not exist in the parent.
56. **How does the app handle them?** `api/app/errors.py` maps the code to HTTP 409/400 and a readable message, plus `mysql_code` and the constraint name. The console shows "MySQL error 1452 – The record you linked to does not exist".
57. **Why not check for duplicates in Python first?** A check-then-insert in the app is itself a race. The UNIQUE constraint is atomic, so we let MySQL decide and translate the error.
58. **Show full CRUD.** Database console → Venues: INSERT, SELECT, UPDATE, DELETE. Roles: the same, plus `UPDATE Users SET role_id`.
59. **What is "archive instead of delete"?** Festivals become CANCELLED, users become DELETED and anonymised, invoices become CANCELLED. History and FKs stay intact.

## I. Application and connection

60. **Architecture?** React → FastAPI (routers validate and authorise, services run transactions) → PyMySQL pool → MySQL. One Docker image; Railway for hosting.
61. **How are credentials handled?** Only through environment variables (`api/.env` locally, git-ignored; Railway variables in production). The repository has only `.env.example`.
62. **How do you prevent SQL injection?** Every query uses parameters (`%s`); user input is never concatenated into SQL. Pydantic validates every request body.
63. **Is any data mocked?** No. Every page reads MySQL. The old SQLite demo route was removed in Lab 3.
64. **Where does the dashboard get its numbers?** From `v_festival_stats`, `v_daily_revenue` and Payments on every request.

## J. KVKK/GDPR and gapless numbering

65. **Do you store TCKN?** No. Date of birth is enough for the age rule (data minimisation). If one were stored, `fn_mask_tail` would mask it in reports.
66. **Do you store card numbers?** No. Only `card_last4` (CHECK: 4 digits, only for CARD). Masked as `**** **** **** 1234`.
67. **How are passwords stored?** bcrypt hash only (CHECK that it starts with `$2`).
68. **Masking views are nice, but who stops someone reading the base table?** `sql/05_reporting_user.sql`: the report account can SELECT only the masked views. Selecting from Users fails with error 1142.
69. **What does "gapless numbering" mean, and why not AUTO_INCREMENT?** Legal documents must be numbered 1, 2, 3 … with no holes. AUTO_INCREMENT values are lost on ROLLBACK, which creates gaps.
70. **How does sp_issue_document guarantee no duplicates and no gaps?** It locks the counter row (FOR UPDATE), increments it and inserts the invoice in the same transaction as the payment. Concurrent payments queue. A rollback undoes the increment too.
71. **What happens to a wrong invoice?** It is cancelled (status, cancelled_at, reason) and keeps its number. The correction gets the next number. DELETE and renumbering are refused by triggers (1644).
72. **How do you prove there are no gaps?** `v_invoice_gap_audit` (gaps = 0) and Q8 (a recursive CTE finds no missing numbers). The 40-thread test with rollbacks gives 1..N exactly.

## K. Business rules (ask any number)

73. **BR-01** max_per_order per tier; ≤ 10 per buyer per festival → CHECK, trigger count, buyer row lock.
74. **BR-02** hard quota; Σ quotas ≤ daily capacity → tier FOR UPDATE, trg_tiers_bi/bu.
75. **BR-03** 10-minute hold → expires_at, expiry job, payment re-check.
76. **BR-04** age ≥ min_age on start date → trg_tickets_bi/bu.
77. **BR-05** one transfer, ≥ 48 h, new QR → UNIQUE(ticket_id), trg_transfers_bi, trg_tickets_bu.
78. **BR-06** refund 90/50/0 % → fn_refund_rate, v_ticket_refund_quote.
79. **BR-07** cancellation → 100 % refunds and stalls annulled, in one transaction.
80. **BR-08** anti-passback → GateScans log, v_ticket_last_scan, ticket row lock.
81. **BR-09** vendor eligibility on apply and approve → trg_alloc_bi/bu.
82. **BR-10** one approved vendor per stall; ≤ 2 stalls per vendor per festival → UNIQUE marker, trigger.
83. **BR-11** fee within 7 days; < 21 days cancel → 50 % penalty → v_allocation_balance, cancelled_at.
84. **BR-12** festival state machine, sell only ON_SALE, price freeze → triggers.
85. **BR-13** exclusive arc; refunds ≤ charges; idempotent webhook → CHECK, trg_payments_bi, UNIQUE(provider_ref).
86. **BR-14** gapless legal numbering. **BR-15** KVKK minimisation and masking. **BR-16** one role per user, enforced by role guards.

## L. Honest limitations (if asked "what would you improve?")

* Capacity is per festival, not per day (no FestivalDays entity).
* No status-history table for festival/order/vendor status changes.
* The dashboard views use correlated subqueries; at millions of rows they would need summary tables or caching.
* The stored procedure's QR token uses SHA2(UUID(), RAND()), which is fine for the demo. The web app uses a cryptographic random source.
