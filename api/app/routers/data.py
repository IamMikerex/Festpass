"""
Database console for the Lab 3 demo: plain CRUD on reference tables (Roles, Venues), role assignment,
the legal document register, KVKK-masked views and the live business queries of sql/03_business_queries.sql.

Deletes are sent to MySQL WITHOUT checking for children first, on purpose: the foreign keys
(ON DELETE RESTRICT) decide, and errors 1062 / 1451 / 1452 are translated by app/errors.py.
"""
import re
from functools import lru_cache
from typing import Annotated

from fastapi import APIRouter
from pydantic import BaseModel, Field, StringConstraints

from ..config import settings
from ..db import db, snapshot, transaction
from ..errors import Conflict, NotFound
from ..schemas import Id
from ..security import Organizer, Staff
from scripts.init_db import statements

router = APIRouter(prefix="/api/data", tags=["database console (CRUD, KVKK, analytics)"])

Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=2, max_length=120)]


class RoleBody(BaseModel):
    role_name: Annotated[str, StringConstraints(strip_whitespace=True, to_upper=True, min_length=3, max_length=30)]
    role_description: Annotated[str, StringConstraints(strip_whitespace=True, min_length=3, max_length=255)]


class VenueBody(BaseModel):
    venue_name: Name
    city: Annotated[str, StringConstraints(strip_whitespace=True, min_length=2, max_length=60)]


class RoleAssignment(BaseModel):
    role_id: Annotated[int, Field(gt=0, le=255)]


class CancelDocument(BaseModel):
    reason: Annotated[str, StringConstraints(strip_whitespace=True, min_length=3, max_length=200)]


# --------------------------------------------------------------------- Roles
@router.get("/roles")
def list_roles(user: Staff):
    return {"roles": db.fetch_all(
        """SELECT r.*, COUNT(u.user_id) AS user_count FROM Roles r LEFT JOIN Users u ON u.role_id = r.role_id
            GROUP BY r.role_id ORDER BY r.role_id""")}


@router.post("/roles", status_code=201)
def create_role(body: RoleBody, user: Organizer):
    return {"role_id": db.insert("INSERT INTO Roles (role_name, role_description) VALUES (%s, %s)",
                                 (body.role_name, body.role_description))}


@router.put("/roles/{role_id}")
def update_role(role_id: Id, body: RoleBody, user: Organizer):
    if role_id <= 5 and db.scalar("SELECT role_name FROM Roles WHERE role_id = %s", (role_id,)) != body.role_name:
        raise Conflict("The five built-in role names are used by the access rules; only their description can change")
    if not db.execute("UPDATE Roles SET role_name = %s, role_description = %s WHERE role_id = %s",
                      (body.role_name, body.role_description, role_id)):
        _exists("Roles", "role_id", role_id)
    return {"ok": True}


@router.delete("/roles/{role_id}")
def delete_role(role_id: Id, user: Organizer):
    # No pre-check: if users still hold this role, MySQL refuses with error 1451 (ON DELETE RESTRICT).
    if not db.execute("DELETE FROM Roles WHERE role_id = %s", (role_id,)):
        raise NotFound("Role not found")
    return {"ok": True}


@router.patch("/users/{user_id}/role")
def assign_role(user_id: Id, body: RoleAssignment, user: Organizer):
    """No pre-check of role_id: a value that is not in Roles is rejected by MySQL (error 1452)."""
    if user_id == user["user_id"]:
        raise Conflict("You cannot change your own role")
    if not db.execute("UPDATE Users SET role_id = %s WHERE user_id = %s", (body.role_id, user_id)):
        _exists("Users", "user_id", user_id)
    return {"ok": True}


# -------------------------------------------------------------------- Venues
@router.get("/venues")
def list_venues(user: Staff):
    return {"venues": db.fetch_all(
        """SELECT v.*, COUNT(f.festival_id) AS festival_count,
                  GROUP_CONCAT(CONCAT(f.name, ' (', YEAR(f.start_date), ')') ORDER BY f.start_date SEPARATOR ', ') AS festivals
             FROM Venues v LEFT JOIN Festivals f ON f.venue_id = v.venue_id
            GROUP BY v.venue_id ORDER BY v.city, v.venue_name""")}


@router.post("/venues", status_code=201)
def create_venue(body: VenueBody, user: Organizer):
    return {"venue_id": db.insert("INSERT INTO Venues (venue_name, city) VALUES (%s, %s)", (body.venue_name, body.city))}


@router.put("/venues/{venue_id}")
def update_venue(venue_id: Id, body: VenueBody, user: Organizer):
    if not db.execute("UPDATE Venues SET venue_name = %s, city = %s WHERE venue_id = %s",
                      (body.venue_name, body.city, venue_id)):
        _exists("Venues", "venue_id", venue_id)
    return {"ok": True}


@router.delete("/venues/{venue_id}")
def delete_venue(venue_id: Id, user: Organizer):
    if not db.execute("DELETE FROM Venues WHERE venue_id = %s", (venue_id,)):
        raise NotFound("Venue not found")
    return {"ok": True}


def _exists(table, key, value):
    if not db.scalar(f"SELECT COUNT(*) FROM {table} WHERE {key} = %s", (value,)):
        raise NotFound(f"{table[:-1]} not found")


# ----------------------------------------------------- Legal document register
@router.get("/invoices")
def invoices(user: Staff, limit: int = 100):
    with snapshot() as s:
        return {
            "audit": s.fetch_all("SELECT * FROM v_invoice_gap_audit ORDER BY fiscal_year DESC, series_code"),
            "invoices": s.fetch_all("SELECT * FROM v_invoice_register ORDER BY invoice_id DESC LIMIT %s",
                                    (max(1, min(limit, 500)),)),
        }


@router.post("/invoices/{invoice_id}/cancel")
def cancel_invoice(invoice_id: Id, body: CancelDocument, user: Organizer):
    """Archive, never delete: the number stays used (gapless numbering). A trigger blocks DELETE outright."""
    with transaction() as tx:
        status = tx.scalar("SELECT status FROM Invoices WHERE invoice_id = %s FOR UPDATE", (invoice_id,))
        if not status:
            raise NotFound("Document not found")
        if status == "CANCELLED":
            raise Conflict("This document is already cancelled")
        tx.execute("UPDATE Invoices SET status = 'CANCELLED', cancel_reason = %s WHERE invoice_id = %s",
                   (body.reason, invoice_id))
    return {"ok": True}


@router.delete("/invoices/{invoice_id}")
def delete_invoice(invoice_id: Id, user: Organizer):
    """Exists only to show that MySQL refuses it (trigger trg_invoices_bd, error 1644)."""
    db.execute("DELETE FROM Invoices WHERE invoice_id = %s", (invoice_id,))
    return {"ok": True}


# --------------------------------------------------------------- KVKK views
MASKED = {"users": "v_users_masked", "payments": "v_payments_masked", "vendors": "v_vendors_masked"}


@router.get("/kvkk/{view}")
def masked(view: str, user: Staff):
    if view not in MASKED:
        raise NotFound("Unknown view")
    return {"view": MASKED[view], "rows": db.fetch_all(f"SELECT * FROM {MASKED[view]} ORDER BY 1 LIMIT 50")}


# ---------------------------------------------- Business queries (03 file, live)
HEADER = re.compile(r"^--\s+(Q\d+)\s+(.*)$")


@lru_cache(maxsize=1)
def business_queries():
    """Parses sql/03_business_queries.sql so the website runs exactly the file handed in."""
    text = (settings.database_dir / "03_business_queries.sql").read_text(encoding="utf-8")
    queries, last = [], None
    for statement in statements(text):
        lines = statement.splitlines()
        code = [l for l in lines if not l.lstrip().startswith("--")]
        if not code or code[0].strip().upper().startswith("USE "):
            continue
        header = next((HEADER.match(l) for l in lines if HEADER.match(l)), None)
        if header:
            title = [header.group(2)] + [l.lstrip("- ").strip() for l in
                                         lines[lines.index(header.group(0)) + 1:] if l.startswith("--     ")]
            key, last = header.group(1), header.group(1)
        else:
            key, title = f"{last}b", ["Follow-up check for " + (last or "")]
        queries.append({"key": key, "title": " ".join(title).strip(), "sql": "\n".join(code).strip()})
    return queries


@router.get("/queries")
def list_queries(user: Staff):
    return {"queries": [{k: q[k] for k in ("key", "title", "sql")} for q in business_queries()]}


@router.get("/queries/{key}")
def run_query(key: str, user: Staff):
    q = next((q for q in business_queries() if q["key"] == key), None)
    if not q:
        raise NotFound("Unknown query")
    with snapshot() as s:  # START TRANSACTION READ ONLY: the queries cannot change data
        rows = s.fetch_all(q["sql"], None)  # None: no %-parameter substitution (LIKE patterns)
    return {**q, "rows": rows, "row_count": len(rows)}
