"""HTTP errors and their JSON shape: {"error": message, "details": ...}."""
import logging
import re

import pymysql
from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

log = logging.getLogger("festpass")


class ApiError(Exception):
    status = 400

    def __init__(self, message, details=None, status=None):
        super().__init__(message)
        self.message, self.details = message, details
        self.status = status or self.status


class BadRequest(ApiError): status = 400
class Unauthorized(ApiError): status = 401
class PaymentFailed(ApiError): status = 402
class Forbidden(ApiError): status = 403
class NotFound(ApiError): status = 404
class Conflict(ApiError): status = 409
class Gone(ApiError): status = 410


DUPLICATE_KEYS = {
    "Users.uq_users_email": "An account with this email already exists",
    "Users.uq_users_phone": "This phone number is already registered",
    "Roles.uq_roles_name": "A role with this name already exists",
    "Venues.uq_venues_name_city": "This venue already exists in that city",
    "Festivals.uq_festivals_name_start": "A festival with this name and start date already exists",
    "TicketTiers.uq_tiers_festival_name": "This festival already has a tier with that name",
    "TicketTransfers.uq_transfers_ticket": "This ticket has already been transferred once (rule 5)",
    "Payments.uq_payments_provider_ref": "This payment was already processed (duplicate provider reference)",
    "Vendors.uq_vendors_tax": "A vendor with this tax number is already registered",
    "Stalls.uq_stalls_code": "This festival already has a stall with that code",
    "StallAllocations.uq_alloc_one_approved": "This stall already has an approved vendor (rule 10)",
    "Invoices.uq_invoices_number": "This legal document number is already used",
}

# Child table named in MySQL's 1451 message -> what the user is told.
REFERENCED_BY = {
    "Users": "users still have this role",
    "Festivals": "festivals are still held at this venue or run by this user",
    "TicketTiers": "this festival still has ticket tiers",
    "Tickets": "tickets were already issued for it",
    "Orders": "orders reference it",
    "StallAllocations": "stall applications reference it",
    "Payments": "payments reference it",
    "Invoices": "legal documents reference it",
    "GateScans": "gate scans reference it",
    "Vendors": "vendors are managed by this user",
    "Stalls": "stalls belong to it",
}

ER_DUP_ENTRY, ER_ROW_IS_REFERENCED, ER_NO_REFERENCED_ROW, ER_CHECK, ER_SIGNAL = 1062, 1451, 1452, 3819, 1644


def _child_table(message):
    found = re.search(r"`[^`]+`\.`(\w+)`, CONSTRAINT `(\w+)`", message or "")
    return found.groups() if found else (None, None)


def from_mysql(err: pymysql.MySQLError) -> ApiError | None:
    """Translates MySQL errors into friendly HTTP errors; `details.mysql_code` keeps the real code for the UI."""
    code, message = (err.args + (None, ""))[:2]
    info = {"mysql_code": code}
    if code == ER_SIGNAL:  # SIGNAL SQLSTATE '45000' from a business-rule trigger
        return Conflict(message, {**info, "source": "trigger"})
    if code == ER_DUP_ENTRY:
        key = re.search(r"for key '([^']+)'", message or "")
        name = key and key.group(1)
        return Conflict(DUPLICATE_KEYS.get(name, "This value already exists and must be unique"),
                        {**info, "constraint": name})
    if code == ER_CHECK:
        rule = re.search(r"Check constraint '(\w+)'", message or "")
        return BadRequest(f"A value breaks a database rule ({rule.group(1) if rule else 'CHECK'})",
                          {**info, "constraint": rule and rule.group(1)})
    if code in (1217, ER_ROW_IS_REFERENCED):
        table, fk = _child_table(message)
        why = REFERENCED_BY.get(table, "other records still reference it")
        return Conflict(f"Cannot delete: {why}. Archive it instead or remove those records first.",
                        {**info, "child_table": table, "constraint": fk})
    if code in (1216, ER_NO_REFERENCED_ROW):
        table, fk = _child_table(message)
        return BadRequest("The record you linked to does not exist (foreign key check failed)",
                          {**info, "child_table": table, "constraint": fk})
    if code in (1205, 1213):
        return ApiError("The system is busy, please try again", info, status=503)
    return None


def _body(err: ApiError):
    return JSONResponse({"error": err.message, "details": err.details}, status_code=err.status)


def install(app: FastAPI):
    @app.exception_handler(ApiError)
    async def api_error(_: Request, err: ApiError):
        return _body(err)

    @app.exception_handler(pymysql.MySQLError)
    async def mysql_error(_: Request, err: pymysql.MySQLError):
        mapped = from_mysql(err)
        if mapped:
            return _body(mapped)
        log.exception("Unhandled database error", exc_info=err)
        return _body(ApiError("Something went wrong on our side", status=500))

    @app.exception_handler(RequestValidationError)
    async def invalid_request(_: Request, err: RequestValidationError):
        issues = [{"field": ".".join(map(str, e["loc"][1:])), "message": e["msg"].removeprefix("Value error, ")}
                  for e in err.errors()]
        text = "; ".join(f"{i['field']}: {i['message']}" if i["field"] else i["message"] for i in issues)
        return _body(BadRequest(text, issues))

    @app.exception_handler(StarletteHTTPException)
    async def http_error(_: Request, err: StarletteHTTPException):
        return _body(ApiError(err.detail if isinstance(err.detail, str) else "Request failed", status=err.status_code))
