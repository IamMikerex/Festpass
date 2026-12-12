# Final audit checklist (Part 7): PASS / FAIL / NOT VERIFIED

Checked on 12 Dec 2026 on MySQL 8.0.46. **PASS** means we ran or inspected it ourselves. **NOT VERIFIED** means we could not, and why.

| # | Item | Status | Evidence / note |
|---|---|---|---|
| 1 | Both previous reports reviewed and upgraded | PASS | Report Sections 6–8 (Lab 1 errors, Lab 2 changes, changelog C-01…C-18) |
| 2 | All Lab 3 requirements reviewed | PASS | Rubric mapped to sections; deductions avoided (DDL runs, no mock UI, README, junction table) |
| 3 | Final ERD redesigned | PASS | 11 → 15 tables, `docs/erd/` |
| 4 | Roles moved into a separate table | PASS | `Roles` + `Users.role_id` FK; seeded 5 roles |
| 5 | Correct role relationship (1 role per user → FK, no junction) | PASS | `fk_users_role`; `test_role_crud_and_1452_on_unknown_role` |
| 6 | Database genuinely normalized | PASS | Section 11; one documented 3NF-not-BCNF choice (Invoices) and one generated-column exception |
| 7 | Three mathematical normalization proofs | PASS | Four proofs: Users/Roles, Festivals/Venues, StallAllocations, Invoices |
| 8 | Physical Crow's Foot ERD matches MySQL | PASS | Generated from `information_schema` of the live DB |
| 9 | DDL executes successfully | PASS (CLI) / NOT VERIFIED (Workbench GUI) | `mysql < sql/01_schema_ddl.sql` exit 0. Run it once in Workbench before the defense |
| 10 | Seed data executes successfully | PASS | `docs/evidence/02_seed_output.txt` |
| 11 | 50–100+ coherent records across core entities | PASS | 1,797 rows in 15 tables, inserted through all constraints and triggers |
| 12 | At least five advanced SQL queries tested | PASS | 8 queries, `docs/evidence/03_queries_output.txt`, test |
| 13 | Dynamic database views implemented | PASS | 14 views (Section 16) |
| 14 | SELECT FOR UPDATE tested | PASS | 20-thread test; two-session replay of `04_concurrency_demo.sql` |
| 15 | Race-condition prevention verified | PASS | Last ticket: 1 OK / 19 SOLD_OUT; buyer cap: 11 tickets before the fix, capped after |
| 16 | Business rules BR-01 … BR-10+ mapped | PASS | BR-01…BR-16 traceability matrix with tests |
| 17 | KVKK/GDPR addressed | PASS | No TCKN/PAN, masked views, reporting user (ERROR 1142 check) |
| 18 | Gapless numbering tested | PASS | 40-thread test with rollbacks, replay Part C, Q8, gap-audit view |
| 19 | AI database audit completed | PASS (with caveat) | Section 19. The same AI helped build the code; re-run the prompt in a second LLM before the defense |
| 20 | Four reflection drafts prepared | PASS (drafts) | Section 20. **Each member must rewrite their own paragraph**; the CED draft is for the squad |
| 21 | Website connected to actual MySQL | PASS (local) | PyMySQL pool; no SQLite or mock data; screenshots from the running app |
| 22 | CREATE, READ, UPDATE, DELETE tested | PASS (local) | Screenshots 07–09; `test_venue_crud_with_1062_and_1451`, role CRUD test |
| 23 | Errors 1062, 1451, 1452 handled | PASS (local) | Screenshots 05, 06, 10; tests |
| 24 | Analytics dashboard connected to MySQL | PASS (local) | Screenshot 02 (`v_festival_stats`, `v_daily_revenue`) |
| 25 | GitHub repository updated | PASS | Branch `claude/project-thread-b18oce` pushed; pull request opened to `main`. **Merging is your decision** |
| 26 | Railway deployment updated and verified | **NOT VERIFIED** | Our test environment's network blocks railway.app. Railway deploys `main` after you merge. See the checklist below |
| 27 | Unified final PDF generated | PASS | `Squad_24_FinalReport.pdf` (delivered in the project chat, not in the repository) |
| 28 | Live defense walkthrough prepared | PASS | `docs/defense/DEMO_SCRIPT.md` |
| 29 | Technical Q&A guide prepared | PASS | `docs/defense/QA_BANK.md` (86 questions) |

## Railway: manual verification after merging (about 10 minutes)

The live database still has the **old schema**. The new code refuses to start on it rather than run on the wrong tables.

1. Back up the Railway MySQL data if you want to keep it: Railway → MySQL service → Data, or run `mysqldump` with the connection details from the Variables tab.
2. Merge the pull request into `main`. Railway rebuilds automatically.
3. The first deploy will **stop** with the message "still has the pre-Lab-3 schema". In the **web service → Variables**, add `ALLOW_LEGACY_REBUILD=1` and redeploy. **This drops the old demo database and loads `sql/01` + `sql/02`. It cannot be undone.**
4. Once the deploy log shows "Database ready: 51 users, 578 tickets", **delete** `ALLOW_LEGACY_REBUILD` so later deploys never rebuild.
5. If the log shows a privilege error for triggers or functions, run `SET GLOBAL log_bin_trust_function_creators = 1;` on the Railway MySQL (Railway's MySQL root user can do this), then redeploy.
6. Check in the browser at https://festpass-web-production.up.railway.app:
   - [ ] Home page lists festivals
   - [ ] Sign in as `organizer@festpass.com` / `Password123!`; the dashboard shows KPIs and charts
   - [ ] Database → SQL analytics → Q1 shows a table and chart
   - [ ] Venues: add, edit and delete a venue; add "ODTU Stadium / Ankara" → 1062; delete ODTU Stadium → 1451
   - [ ] Roles: assign role_id 99 → 1452
   - [ ] Legal documents: gaps = 0
   - [ ] Sign in as `can@festpass.com`, buy a ticket and pay with card `4242 4242 4242 4242` → My tickets shows it; Legal documents shows a new FPI number
7. Only after all boxes are ticked can item 26 be marked PASS.
