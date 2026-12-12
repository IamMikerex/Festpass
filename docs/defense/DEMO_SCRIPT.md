# FestPass: 5-minute live demo script (Squad 24, 14 Dec 2026)

**Before you enter the room (10 minutes early)**

1. Start MySQL. Open **MySQL Workbench** with **two** connections to the same server (Home → click the connection twice, so you have two separate sessions, "Tab 1" and "Tab 2").
2. In Tab 1 run `sql/01_schema_ddl.sql`, then `sql/02_data_seed.sql` (fresh data and dates). Check that the last result shows the row counts (Users 51, Tickets 578 …).
3. Start the website: `docker compose up -d --build` (or `npm run dev:api` + `npm run dev:client`). Open http://localhost:8000 (or the Railway URL, if you checked it works) in a browser. Sign in as **organizer@festpass.com / Password123!** in one browser tab. Keep a second tab on `/admin/database`.
4. Have `docs/erd/erd.png` and `docs/history/lab2_erd.png` open in an image viewer.
5. Open `sql/03_business_queries.sql` and `sql/04_concurrency_demo.sql` in Workbench (do not run 04 yet). Run **PART 0** of 04 once, so "Last Chance" shows remaining = 1.

Assign speakers in advance. Suggested: BO 0:00–1:00, DD 1:00–2:15, AID 2:15–3:30, the squad member presenting CED 3:30–5:00. Everyone must be able to do every step.

| Time | Who | Open / click / run | Say |
|---|---|---|---|
| 0:00 | BO | Website home page | "FestPass sells named tickets for multi-day festivals, runs gate check-in and rents stalls to vendors, all on one MySQL database. Lab 1 named six problems: overselling, touting, double-booked stalls, expired permits, refund disputes and no audit trail. Lab 3 added legal invoice numbering and KVKK." |
| 0:30 | BO | (talk) | "Differentiation: Ticketmaster and Eventbrite sell tickets, but neither manages vendor stalls in the same system. We enforce rules in the database, so overselling is prevented at the moment it would happen, refunds can never exceed charges, and every payment gets a gapless invoice number." |
| 1:00 | DD | Image viewer: Lab 2 ERD, then `docs/erd/erd.png` | "Lab 2 had 11 tables. The final model has 15. Users had a role ENUM; we moved roles into a Roles table because a role has its own description and must exist without users. Each user has exactly one role, so it is a foreign key, not a junction table. Venue name and city sat in Festivals: festival → venue → city was a transitive dependency, a 3NF violation, so we created Venues. We also added Invoices and DocumentSequences for legal numbering." |
| 1:45 | DD | Workbench navigator: expand `festpass` → Tables → `StallAllocations` → Foreign Keys tab (or run `SHOW CREATE TABLE StallAllocations;`) | "This is our M:N junction between Vendors and Stalls. Its PK is allocation_id, it has two FKs with RESTRICT, and `UNIQUE(stall_id, approved_marker)` guarantees at most one approved vendor per stall." |
| 2:15 | AID | Workbench: run **Q1** in `03_business_queries.sql` (place the cursor in Q1, Ctrl+Enter) | "Two CTEs aggregate ticket and stall revenue separately; RANK and a windowed SUM give each festival's rank and share." Point at Istanbul Sound 37.7 %. |
| 2:35 | AID | Run **Q8** | "A recursive CTE generates every invoice number 1 to N and anti-joins the real invoices. Empty result = no gaps." |
| 2:50 | AID | `04_concurrency_demo.sql` **PART A**: Tab 1 step 1, then Tab 2 step 2 (the spinner keeps turning), then Tab 1 step 3 (COMMIT), then Tab 2 step 4 | "Two buyers, one last ticket. Tab 1 locks the tier row with SELECT … FOR UPDATE. Tab 2 waits on the lock. After Tab 1 commits, Tab 2 re-counts: 3 sold, quota 3, so it rolls back. Without the lock, both would have seen one left and the tier would be oversold. Our test runs this with 20 parallel buyers: exactly one succeeds." |
| 3:30 | CED | Browser: Dashboard `/admin` | "Every KPI and chart is queried live from MySQL views: v_festival_stats and v_daily_revenue." |
| 3:50 | CED | Database console → **Venues**: add "Izmir Arena", "Izmir" → Edit → rename → Delete | "Create, read, update and delete on the Venues table, live." |
| 4:15 | CED | Venues: add "ODTU Stadium", "Ankara" → **1062**. Delete ODTU Stadium → **1451** | "Duplicate key: MySQL 1062, shown as a friendly message. Deleting a venue that still hosts festivals: 1451, the foreign key protects it." |
| 4:30 | CED | **Roles** tab → assign role_id 99 to a user → **1452** | "A foreign key pointing to a role that does not exist: 1452. The app does not pre-check; MySQL decides and we explain." |
| 4:45 | CED | **Legal documents** tab → "Try delete" on an invoice → 1644; point at gaps = 0. Optionally **KVKK** tab | "Invoices are never deleted, only cancelled; the trigger refuses. Cards are stored as the last 4 digits only, and reports read masked views." |
| 5:00 | — | Stop | |

**If something fails:** if the website does not start, show CRUD and the errors in Workbench instead (`INSERT INTO Venues …` twice → 1062; `DELETE FROM Venues WHERE venue_name='ODTU Stadium'` → 1451; `UPDATE Users SET role_id = 99 WHERE user_id = 10` → 1452). If PART A gets stuck, run `ROLLBACK;` in both tabs and then PART 0.
