"""
Lab 3 requirements against a real MySQL server (the festpass_test copy built from sql/01 + sql/02):
race-condition control with SELECT ... FOR UPDATE, gapless legal numbering, CRUD with MySQL errors
1062 / 1451 / 1452, KVKK masking and the business queries of sql/03_business_queries.sql.
"""
import random
import threading
from concurrent.futures import ThreadPoolExecutor

import pymysql
import pytest

from app.db import connect, db


def fresh_conn():
    conn = connect()
    conn.autocommit(True)
    return conn


@pytest.fixture(scope="module")
def last_chance(base_url):
    return db.fetch_one("SELECT * FROM v_tier_availability WHERE tier_name = 'Last Chance'")


# ------------------------------------------------------------- concurrency
def test_seed_leaves_exactly_one_last_chance_ticket(last_chance):
    assert (last_chance["quota"], last_chance["sold"], last_chance["remaining"]) == (3, 2, 1)


def test_for_update_prevents_overselling_the_last_ticket(last_chance):
    """20 buyers on 20 separate connections call sp_purchase_tickets at the same instant."""
    buyers = [r["user_id"] for r in db.fetch_all(
        "SELECT user_id FROM Users WHERE email LIKE 'fan%%@example.com' ORDER BY user_id LIMIT 20")]
    start = threading.Barrier(len(buyers))

    def attempt(buyer_id):
        conn = fresh_conn()
        try:
            with conn.cursor() as cur:
                start.wait()  # release all threads together
                cur.execute("CALL sp_purchase_tickets(%s, %s, 1, @o, @m)", (buyer_id, last_chance["tier_id"]))
                cur.execute("SELECT @o AS order_id, @m AS message")
                return cur.fetchone()
        finally:
            conn.close()

    with ThreadPoolExecutor(len(buyers)) as pool:
        results = list(pool.map(attempt, buyers))
    messages = [r["message"] for r in results]
    print("\nFOR UPDATE race:", {m: messages.count(m) for m in set(messages)})
    assert messages.count("OK") == 1, messages
    assert all(m == "OK" or m.startswith("SOLD_OUT") for m in messages), messages
    after = db.fetch_one("SELECT sold, remaining FROM v_tier_availability WHERE tier_id = %s", (last_chance["tier_id"],))
    assert (after["sold"], after["remaining"]) == (3, 0), "never more tickets than the quota"


def test_without_lock_the_race_is_real(last_chance):
    """Control experiment: the same check-then-insert WITHOUT FOR UPDATE oversells (shows why the lock matters)."""
    tier_id, quota = last_chance["tier_id"], last_chance["quota"]
    conn_a, conn_b = fresh_conn(), fresh_conn()
    try:
        a, b = conn_a.cursor(), conn_b.cursor()
        db.execute("UPDATE TicketTiers SET quota = quota + 1 WHERE tier_id = %s", (tier_id,))  # 1 seat free again
        for cur in (a, b):
            cur.execute("START TRANSACTION")
        a.execute("SELECT COUNT(*) AS n FROM Tickets WHERE tier_id = %s AND status IN ('VALID','CHECKED_IN')", (tier_id,))
        b.execute("SELECT COUNT(*) AS n FROM Tickets WHERE tier_id = %s AND status IN ('VALID','CHECKED_IN')", (tier_id,))
        seen_a, seen_b = a.fetchone()["n"], b.fetchone()["n"]
        assert seen_a == seen_b == quota, "both transactions believe one ticket is left"
        for cur in (a, b):  # both "pass" the check and would insert: oversold by one
            cur.execute("ROLLBACK")
    finally:
        conn_a.close()
        conn_b.close()
        db.execute("UPDATE TicketTiers SET quota = quota - 1 WHERE tier_id = %s", (tier_id,))


# --------------------------------------------------------- gapless numbering
def test_gapless_numbers_under_concurrency_with_rollbacks():
    """40 concurrent payment transactions; about half roll back after drawing a number. No gaps, no duplicates."""
    order_id = db.scalar("SELECT order_id FROM Orders WHERE status = 'PAID' ORDER BY order_id LIMIT 1")
    before = db.scalar("SELECT last_number FROM DocumentSequences WHERE series_code = 'FPI' AND fiscal_year = YEAR(NOW())")
    rng = random.Random(24)
    plan = [rng.random() < 0.5 for _ in range(40)]  # True = commit
    start = threading.Barrier(len(plan))

    def payment(i_commit):
        i, commit = i_commit
        conn = fresh_conn()
        try:
            with conn.cursor() as cur:
                start.wait()
                cur.execute("START TRANSACTION")
                cur.execute("INSERT INTO Payments (order_id, payment_type, amount, method, status, provider_ref) "
                            "VALUES (%s, 'CHARGE', 1.00, 'WALLET', 'CAPTURED', %s)", (order_id, f"GAPTEST-{i}"))
                cur.execute("CALL sp_issue_document(LAST_INSERT_ID(), NULL, @doc)")
                cur.execute("COMMIT" if commit else "ROLLBACK")
        finally:
            conn.close()

    with ThreadPoolExecutor(len(plan)) as pool:
        list(pool.map(payment, enumerate(plan)))

    after = db.scalar("SELECT last_number FROM DocumentSequences WHERE series_code = 'FPI' AND fiscal_year = YEAR(NOW())")
    assert after - before == sum(plan), "rolled-back transactions did not consume numbers"
    audit = db.fetch_all("SELECT * FROM v_invoice_gap_audit")
    assert all(row["gaps"] == 0 for row in audit), audit
    numbers = [r["sequence_no"] for r in db.fetch_all(
        "SELECT sequence_no FROM Invoices WHERE series_code = 'FPI' AND fiscal_year = YEAR(NOW()) ORDER BY sequence_no")]
    assert numbers == list(range(1, after + 1)), "1..N with no gap and no duplicate"


def test_documents_are_never_deleted_or_renumbered():
    inv = db.fetch_one("SELECT invoice_id, sequence_no FROM Invoices ORDER BY invoice_id LIMIT 1")
    for sql in ("DELETE FROM Invoices WHERE invoice_id = %s",
                "UPDATE Invoices SET sequence_no = sequence_no + 1000 WHERE invoice_id = %s"):
        with pytest.raises(pymysql.err.OperationalError) as e:
            db.execute(sql, (inv["invoice_id"],))
        assert e.value.args[0] == 1644


def test_checkout_issues_an_invoice_and_keeps_only_card_last4(api, tokens):
    tier = next(t for t in api("GET", "/api/festivals/1").data["tiers"] if t["tier_name"] == "Early Bird")
    order = api("POST", "/api/orders", tokens["elif"], {"festival_id": 1, "items": [{"tier_id": tier["tier_id"], "quantity": 1}]})
    assert order.status_code == 201, order.data
    order_id = order.data["order"]["order_id"] if "order" in order.data else order.data["order_id"]
    paid = api("POST", f"/api/orders/{order_id}/pay", tokens["elif"], {"method": "CARD", "card_number": "4111111111114242"})
    assert paid.status_code == 200, paid.data
    p = db.fetch_one("SELECT payment_id, card_last4 FROM Payments WHERE order_id = %s AND status = 'CAPTURED'", (order_id,))
    assert p["card_last4"] == "4242"
    doc = db.fetch_one("SELECT document_no, document_type FROM v_invoice_register WHERE payment_id = %s", (p["payment_id"],))
    assert doc and doc["document_type"] == "INVOICE" and doc["document_no"].startswith("FPI-")
    masked = db.fetch_one("SELECT card_masked FROM v_payments_masked WHERE payment_id = %s", (p["payment_id"],))
    assert masked["card_masked"] == "**** **** **** 4242"


# ------------------------------------------------------- CRUD + MySQL errors
def test_venue_crud_with_1062_and_1451(api, tokens):
    org = tokens["organizer"]
    created = api("POST", "/api/data/venues", org, {"venue_name": "Test Arena", "city": "Eskisehir"})
    assert created.status_code == 201
    vid = created.data["venue_id"]
    dup = api("POST", "/api/data/venues", org, {"venue_name": "Test Arena", "city": "Eskisehir"})
    assert dup.status_code == 409 and dup.data["details"]["mysql_code"] == 1062
    assert api("PUT", f"/api/data/venues/{vid}", org, {"venue_name": "Test Arena 2", "city": "Eskisehir"}).status_code == 200
    names = [v["venue_name"] for v in api("GET", "/api/data/venues", org).data["venues"]]
    assert "Test Arena 2" in names
    used = db.scalar("SELECT venue_id FROM Venues WHERE venue_name = 'ODTU Stadium'")
    refused = api("DELETE", f"/api/data/venues/{used}", org)
    assert refused.status_code == 409 and refused.data["details"]["mysql_code"] == 1451
    assert "festivals" in refused.data["error"]
    assert api("DELETE", f"/api/data/venues/{vid}", org).status_code == 200


def test_role_crud_and_1452_on_unknown_role(api, tokens):
    org = tokens["organizer"]
    r = api("POST", "/api/data/roles", org, {"role_name": "volunteer", "role_description": "Unpaid helper at info desks"})
    assert r.status_code == 201
    rid = r.data["role_id"]
    assert api("POST", "/api/data/roles", org, {"role_name": "VOLUNTEER", "role_description": "dup"}).data["details"]["mysql_code"] == 1062
    fan = db.scalar("SELECT user_id FROM Users WHERE email = 'fan30@example.com'")
    bad = api("PATCH", f"/api/data/users/{fan}/role", org, {"role_id": 99})
    assert bad.status_code == 400 and bad.data["details"]["mysql_code"] == 1452
    assert api("PATCH", f"/api/data/users/{fan}/role", org, {"role_id": rid}).status_code == 200
    in_use = api("DELETE", f"/api/data/roles/{rid}", org)
    assert in_use.status_code == 409 and in_use.data["details"]["mysql_code"] == 1451
    assert api("PATCH", f"/api/data/users/{fan}/role", org, {"role_id": 1}).status_code == 200
    assert api("DELETE", f"/api/data/roles/{rid}", org).status_code == 200
    org_id = db.scalar("SELECT user_id FROM Users WHERE email = 'organizer2@festpass.com'")
    blocked = api("PATCH", f"/api/data/users/{org_id}/role", org, {"role_id": 1})
    assert blocked.status_code == 409 and "runs festivals" in blocked.data["error"]


def test_festival_form_reuses_venues(api, tokens):
    org = tokens["organizer"]
    before = db.scalar("SELECT COUNT(*) FROM Venues")
    r = api("POST", "/api/festivals", org, {"name": "Venue Reuse Fest", "venue_name": "ODTU Stadium", "city": "Ankara",
                                           "start_date": "2027-06-01", "end_date": "2027-06-02", "daily_capacity": 500})
    assert r.status_code == 201
    assert db.scalar("SELECT COUNT(*) FROM Venues") == before, "same venue + city is not duplicated"
    assert api("DELETE", f"/api/festivals/{r.data['festival_id']}", org).status_code == 200


# --------------------------------------------------- KVKK + business queries
def test_kvkk_views_mask_personal_data(api, tokens):
    users = api("GET", "/api/data/kvkk/users", tokens["auditor"]).data["rows"]
    assert users and all("@" in u["email_masked"] and "***" in u["email_masked"] for u in users)
    vendors = api("GET", "/api/data/kvkk/vendors", tokens["auditor"]).data["rows"]
    assert all(v["tax_number_masked"].startswith("******") for v in vendors)
    assert db.scalar("SELECT fn_mask_tail('12345678901', 2)") == "*********01"  # TCKN pattern (not stored)


def test_every_business_query_runs_on_live_mysql(api, tokens):
    queries = api("GET", "/api/data/queries", tokens["auditor"]).data["queries"]
    assert len([q for q in queries if not q["key"].endswith("b")]) >= 5
    for q in queries:
        r = api("GET", f"/api/data/queries/{q['key']}", tokens["auditor"])
        assert r.status_code == 200, (q["key"], r.data)
        if q["key"] != "Q8":  # Q8 lists missing numbers: empty is the correct answer
            assert r.data["row_count"] > 0, q["key"]


def test_buyer_cap_holds_when_one_buyer_checks_out_twice_in_parallel(base_url):
    """AI-audit finding: the tier lock alone does not serialise ONE buyer buying two DIFFERENT tiers, so two
    parallel app checkouts (6 + 5 tickets) could both pass the 10-per-festival cap. create_order now locks the
    buyer row first. A blocker session holds both tier rows so the two checkouts start together."""
    from types import SimpleNamespace
    from app.errors import Conflict
    from app.services.orders import create_order

    fest = db.fetch_one(
        """SELECT t.festival_id, MIN(t.tier_id) AS t1, MAX(t.tier_id) AS t2
             FROM v_tier_availability v JOIN TicketTiers t ON t.tier_id = v.tier_id
             JOIN Festivals f ON f.festival_id = t.festival_id
            WHERE f.status = 'ON_SALE' AND v.remaining >= 6 AND t.max_per_order >= 6
              AND NOW() BETWEEN t.sale_start AND t.sale_end
            GROUP BY t.festival_id HAVING COUNT(*) >= 2 ORDER BY t.festival_id LIMIT 1""")
    db.execute(
        """INSERT INTO Users (role_id, email, password_hash, full_name, date_of_birth)
           SELECT role_id, 'cap.race@example.com', '$2b$12$abcdefghijklmnopqrstuuJ0123456789012345678901234567',
                  'Cap Race', '1995-05-05' FROM Roles WHERE role_name = 'ATTENDEE'""")
    buyer = db.fetch_one("SELECT * FROM v_users WHERE email = 'cap.race@example.com'")

    blocker = fresh_conn()
    blocker.cursor().execute("START TRANSACTION")
    blocker.cursor().execute("SELECT tier_id FROM TicketTiers WHERE tier_id IN (%s, %s) FOR UPDATE", (fest["t1"], fest["t2"]))
    results = {}

    def checkout(tier_id, qty):
        try:
            item = SimpleNamespace(tier_id=tier_id, quantity=qty, holder_emails=[])
            results[tier_id] = create_order(buyer, fest["festival_id"], [item])
        except Conflict as exc:
            results[tier_id] = f"Conflict: {exc}"

    threads = [threading.Thread(target=checkout, args=(fest["t1"], 6)),
               threading.Thread(target=checkout, args=(fest["t2"], 5))]
    for t in threads:
        t.start()
    threading.Event().wait(1.0)
    blocker.rollback()      # release both tiers at once
    blocker.close()
    for t in threads:
        t.join(30)
    held = db.scalar(
        """SELECT COUNT(*) FROM Tickets tk JOIN Orders o ON o.order_id = tk.order_id
            WHERE o.buyer_id = %s AND tk.status IN ('VALID','CHECKED_IN')""", (buyer["user_id"],))
    print("\nBuyer-cap race:", results, "| tickets held:", held)
    assert held <= 10, "rule 1 broken: one buyer holds more than 10 tickets"
    assert sum(isinstance(v, str) and "rule 1" in v for v in results.values()) == 1, results
