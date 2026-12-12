-- =====================================================================
-- FestPass · Squad 24 · Lab 3 · 03_business_queries.sql
-- Eight advanced analytics queries. Run after 01 and 02.
-- Techniques: multi-table JOINs, GROUP BY / HAVING, CTEs (incl. recursive),
-- window functions (RANK, DENSE_RANK, ROW_NUMBER, LAG, SUM OVER with frames,
-- NTILE), conditional aggregation and the Conger views of 01_schema_ddl.sql.
-- =====================================================================
USE festpass;

-- ---------------------------------------------------------------------
-- Q1  Which festivals earn the most, and what share of total revenue does
--     each one bring? (CTE + JOIN + RANK + windowed SUM)
-- Revenue = captured charges minus captured refunds, tickets and stalls.
-- ---------------------------------------------------------------------
-- Each money stream is aggregated in its own CTE first, so joining tickets
-- and stalls cannot multiply rows (a classic fan-out trap).
WITH ticket_money AS (
  SELECT o.festival_id, SUM(IF(p.payment_type = 'CHARGE', p.amount, -p.amount)) AS ticket_revenue
    FROM Payments p JOIN Orders o ON o.order_id = p.order_id
   WHERE p.status = 'CAPTURED'
   GROUP BY o.festival_id
), stall_money AS (
  SELECT s.festival_id, SUM(IF(p.payment_type = 'CHARGE', p.amount, -p.amount)) AS stall_revenue
    FROM Payments p JOIN StallAllocations a ON a.allocation_id = p.allocation_id
    JOIN Stalls s ON s.stall_id = a.stall_id
   WHERE p.status = 'CAPTURED'
   GROUP BY s.festival_id
)
SELECT f.name, v.city, f.status,
       COALESCE(tm.ticket_revenue, 0) AS ticket_revenue,
       COALESCE(sm.stall_revenue, 0)  AS stall_revenue,
       COALESCE(tm.ticket_revenue, 0) + COALESCE(sm.stall_revenue, 0) AS total_revenue,
       RANK() OVER (ORDER BY COALESCE(tm.ticket_revenue, 0) + COALESCE(sm.stall_revenue, 0) DESC) AS revenue_rank,
       ROUND(100 * (COALESCE(tm.ticket_revenue, 0) + COALESCE(sm.stall_revenue, 0))
             / SUM(COALESCE(tm.ticket_revenue, 0) + COALESCE(sm.stall_revenue, 0)) OVER (), 1) AS pct_of_all_revenue
  FROM Festivals f
  JOIN Venues v ON v.venue_id = f.venue_id
  LEFT JOIN ticket_money tm ON tm.festival_id = f.festival_id
  LEFT JOIN stall_money  sm ON sm.festival_id = f.festival_id
 ORDER BY revenue_rank;

-- ---------------------------------------------------------------------
-- Q2  Which ticket tiers are selling fastest? Show sell-through and keep
--     only tiers that have sold at least 1 % of their quota.
--     (JOIN + GROUP BY + HAVING + DENSE_RANK partitioned by festival)
-- ---------------------------------------------------------------------
SELECT f.name AS festival, t.tier_name, t.price, t.quota,
       COUNT(tk.ticket_id)                                         AS sold,
       t.quota - COUNT(tk.ticket_id)                               AS remaining,
       ROUND(100 * COUNT(tk.ticket_id) / t.quota, 2)               AS sell_through_pct,
       COUNT(tk.ticket_id) * t.price                               AS gross_value,
       DENSE_RANK() OVER (PARTITION BY f.festival_id
                          ORDER BY COUNT(tk.ticket_id) / t.quota DESC) AS rank_in_festival
  FROM TicketTiers t
  JOIN Festivals f ON f.festival_id = t.festival_id
  LEFT JOIN Tickets tk ON tk.tier_id = t.tier_id AND tk.status IN ('VALID','CHECKED_IN')
 GROUP BY f.festival_id, f.name, t.tier_id, t.tier_name, t.price, t.quota
HAVING COUNT(tk.ticket_id) >= 0.01 * t.quota
 ORDER BY sell_through_pct DESC;

-- ---------------------------------------------------------------------
-- Q3  Who are the top 3 customers of each festival by net spend?
--     (CTE + 4-table JOIN + ROW_NUMBER PARTITION BY)
-- ---------------------------------------------------------------------
WITH spend AS (
  SELECT o.festival_id, o.buyer_id,
         COUNT(DISTINCT o.order_id) AS orders,
         SUM(IF(p.payment_type = 'CHARGE', p.amount, -p.amount)) AS net_spend
    FROM Orders o
    JOIN Payments p ON p.order_id = o.order_id AND p.status = 'CAPTURED'
   GROUP BY o.festival_id, o.buyer_id
), ranked AS (
  SELECT s.*, ROW_NUMBER() OVER (PARTITION BY s.festival_id ORDER BY s.net_spend DESC, s.buyer_id) AS rn
    FROM spend s
)
SELECT f.name AS festival, r.rn AS position, r.buyer_id AS customer_id, um.name_masked AS customer, um.email_masked,
       r.orders, r.net_spend
  FROM ranked r
  JOIN Festivals f       ON f.festival_id = r.festival_id
  JOIN v_users_masked um ON um.user_id = r.buyer_id          -- KVKK: reports use masked identities
 WHERE r.rn <= 3
 ORDER BY f.name, r.rn;

-- ---------------------------------------------------------------------
-- Q4  How do daily ticket sales trend? Daily revenue, running total per
--     festival and a 7-day moving average. (Window frames + LAG)
-- ---------------------------------------------------------------------
WITH daily AS (
  SELECT o.festival_id, DATE(p.processed_at) AS sale_day,
         SUM(IF(p.payment_type = 'CHARGE', p.amount, -p.amount)) AS revenue
    FROM Payments p JOIN Orders o ON o.order_id = p.order_id
   WHERE p.status = 'CAPTURED'
   GROUP BY o.festival_id, DATE(p.processed_at)
)
SELECT f.name AS festival, d.sale_day, d.revenue,
       SUM(d.revenue) OVER (PARTITION BY d.festival_id ORDER BY d.sale_day
                            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)       AS running_total,
       ROUND(AVG(d.revenue) OVER (PARTITION BY d.festival_id ORDER BY d.sale_day
                                  ROWS BETWEEN 6 PRECEDING AND CURRENT ROW), 2)    AS moving_avg_7d,
       d.revenue - LAG(d.revenue) OVER (PARTITION BY d.festival_id ORDER BY d.sale_day) AS change_vs_prev_day
  FROM daily d JOIN Festivals f ON f.festival_id = d.festival_id
 ORDER BY f.name, d.sale_day;

-- ---------------------------------------------------------------------
-- Q5  Which vendors are reliable partners? Approved stalls, fees paid,
--     outstanding balance; keep vendors with at least one approval.
--     (Junction-table JOINs + conditional aggregation + HAVING + view)
-- ---------------------------------------------------------------------
SELECT vm.legal_name, vm.tax_number_masked, vm.category,
       COUNT(*)                                             AS applications,
       SUM(a.status = 'APPROVED')                           AS approved,
       SUM(a.status = 'REJECTED')                           AS rejected,
       SUM(a.status = 'CANCELLED')                          AS cancelled,
       COUNT(DISTINCT s.festival_id)                        AS festivals,
       SUM(b.paid_amount - b.refunded_amount)               AS net_fees_paid,
       SUM(b.outstanding_fee)                               AS outstanding_fees,
       ROUND(100 * SUM(a.status = 'APPROVED') / COUNT(*), 0) AS approval_rate_pct
  FROM StallAllocations a
  JOIN v_vendors_masked vm     ON vm.vendor_id = a.vendor_id
  JOIN Stalls s                ON s.stall_id = a.stall_id
  JOIN v_allocation_balance b  ON b.allocation_id = a.allocation_id
 GROUP BY a.vendor_id, vm.legal_name, vm.tax_number_masked, vm.category
HAVING SUM(a.status = 'APPROVED') >= 1
 ORDER BY net_fees_paid DESC;

-- ---------------------------------------------------------------------
-- Q6  When and where are the gates busiest? Accepted entries per gate and
--     hour, share of the gate's traffic and the peak hour per gate.
--     (GROUP BY + windowed SUM + RANK; drives gate staffing)
-- ---------------------------------------------------------------------
WITH hourly AS (
  SELECT t.festival_id, gs.gate_code, HOUR(gs.scanned_at) AS hour_of_day,
         SUM(gs.direction = 'IN' AND gs.result = 'ACCEPTED')  AS entries,
         SUM(gs.result LIKE 'REJECTED%')                       AS rejections
    FROM GateScans gs
    JOIN Tickets tk    ON tk.ticket_id = gs.ticket_id
    JOIN TicketTiers t ON t.tier_id = tk.tier_id
   GROUP BY t.festival_id, gs.gate_code, HOUR(gs.scanned_at)
)
SELECT f.name AS festival, h.gate_code, h.hour_of_day, h.entries, h.rejections,
       ROUND(100 * h.entries / SUM(h.entries) OVER (PARTITION BY h.festival_id, h.gate_code), 1) AS pct_of_gate,
       RANK() OVER (PARTITION BY h.festival_id, h.gate_code ORDER BY h.entries DESC) AS busy_rank
  FROM hourly h JOIN Festivals f ON f.festival_id = h.festival_id
 ORDER BY f.name, h.gate_code, busy_rank
 LIMIT 40;

-- ---------------------------------------------------------------------
-- Q7  Attendance and no-show analysis: of the paid tickets of each LIVE or
--     COMPLETED festival, how many checked in, and which spend quartile do
--     no-show buyers fall into? (CTE + NTILE + anti-join with NOT EXISTS)
-- ---------------------------------------------------------------------
WITH paid_tickets AS (
  SELECT t.festival_id, tk.ticket_id, o.buyer_id, t.price,
         EXISTS (SELECT 1 FROM GateScans gs WHERE gs.ticket_id = tk.ticket_id
                    AND gs.result = 'ACCEPTED' AND gs.direction = 'IN') AS attended
    FROM Tickets tk
    JOIN TicketTiers t ON t.tier_id = tk.tier_id
    JOIN Orders o      ON o.order_id = tk.order_id AND o.status = 'PAID'
    JOIN Festivals f   ON f.festival_id = t.festival_id AND f.status IN ('LIVE','COMPLETED')
), by_buyer AS (
  SELECT festival_id, buyer_id, SUM(price) AS spend, SUM(attended) AS attended, COUNT(*) AS tickets,
         NTILE(4) OVER (PARTITION BY festival_id ORDER BY SUM(price)) AS spend_quartile
    FROM paid_tickets GROUP BY festival_id, buyer_id
)
SELECT f.name AS festival, b.spend_quartile,
       COUNT(*)                                   AS buyers,
       SUM(b.tickets)                             AS tickets,
       SUM(b.attended)                            AS checked_in,
       SUM(b.tickets) - SUM(b.attended)           AS no_shows,
       ROUND(100 * SUM(b.attended) / SUM(b.tickets), 1) AS attendance_pct
  FROM by_buyer b JOIN Festivals f ON f.festival_id = b.festival_id
 GROUP BY f.name, b.spend_quartile
 ORDER BY f.name, b.spend_quartile;

-- ---------------------------------------------------------------------
-- Q8  Compliance audit: are the legal document numbers gapless? A recursive
--     CTE generates every number 1..last_number for each series/year and an
--     anti-join lists any number that has no document (expected: no rows).
--     A LAG check confirms consecutive numbers follow issue order.
-- ---------------------------------------------------------------------
WITH RECURSIVE expected (series_code, fiscal_year, n, last_number) AS (
  SELECT series_code, fiscal_year, 1, last_number FROM DocumentSequences WHERE last_number > 0
  UNION ALL
  SELECT series_code, fiscal_year, n + 1, last_number FROM expected WHERE n < last_number
)
SELECT e.series_code, e.fiscal_year, e.n AS missing_number
  FROM expected e
 WHERE NOT EXISTS (SELECT 1 FROM Invoices i
                    WHERE i.series_code = e.series_code AND i.fiscal_year = e.fiscal_year AND i.sequence_no = e.n);

SELECT series_code, fiscal_year,
       COUNT(*) AS documents,
       SUM(step <> 1) AS numbering_breaks,
       SUM(issued_at < prev_issued) AS out_of_order_dates
  FROM (SELECT series_code, fiscal_year, sequence_no, issued_at,
               sequence_no - LAG(sequence_no) OVER w AS step,
               LAG(issued_at) OVER w AS prev_issued
          FROM Invoices
        WINDOW w AS (PARTITION BY series_code, fiscal_year ORDER BY sequence_no)) x
 GROUP BY series_code, fiscal_year;
