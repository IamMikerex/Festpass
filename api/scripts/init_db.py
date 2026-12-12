"""
Builds the FestPass MySQL database (DB_NAME, default `festpass`) from sql/01_schema_ddl.sql
(tables, triggers, procedures, views) followed by sql/02_data_seed.sql (demo data).
Understands the MySQL CLI's DELIMITER directive used by triggers and procedures.

    python -m scripts.init_db             create it; refuses if the database already has data
    python -m scripts.init_db --if-empty  same, but exits quietly when data exists (used on deploy)
    python -m scripts.init_db --reset     DROP and rebuild (local only; refused when APP_ENV=production)
    With --if-empty, a database that still has the pre-Lab-3 schema stops the start-up with a message,
    unless ALLOW_LEGACY_REBUILD=1 is set (one deploy), which drops it and loads the Lab 3 scripts.

Back up first with `python -m scripts.backup_db`.
"""
import os
import re
import sys

from app.config import settings
from app.db import connect

DELIMITER = re.compile(r"^\s*DELIMITER\s+(\S+)\s*$", re.IGNORECASE)
TRAILING_COMMENT = re.compile(r"\s+--\s[^'\"]*$")
COMMENT_OR_BLANK = re.compile(r"^\s*(--.*)?$")
# The script names `festpass`; these statements are retargeted to DB_NAME (tests use a separate database).
TARGET = re.compile(r"^((?:DROP|CREATE) DATABASE (?:IF EXISTS )?|USE )festpass\b", re.IGNORECASE | re.MULTILINE)
SCRIPTS = ("01_schema_ddl.sql", "02_data_seed.sql")
NAMED = re.compile(r"^\s*(?:(?:DROP|CREATE) DATABASE (?:IF EXISTS )?|USE )`?(\w+)", re.IGNORECASE | re.MULTILINE)


def statements(sql: str):
    delimiter, buffer = ";", []
    for line in sql.splitlines():
        if match := DELIMITER.match(line):
            delimiter = match.group(1)
            continue
        line = TRAILING_COMMENT.sub("", line)  # `...; -- note` ends a statement too
        buffer.append(line)
        if line.rstrip().endswith(delimiter):
            statement = "\n".join(buffer).rstrip()[: -len(delimiter)].strip()
            buffer = []
            if not all(COMMENT_OR_BLANK.match(text) for text in statement.splitlines()):
                yield statement
    if "".join(buffer).strip():
        yield "\n".join(buffer).strip()


def has_data(cur, name):
    return cur.execute("SELECT 1 FROM information_schema.tables WHERE table_schema = %s AND table_name = 'Users'", (name,))


def is_legacy(cur, name):
    """The pre-Lab-3 schema has Users but no Roles table (role was an ENUM column)."""
    return has_data(cur, name) and not cur.execute(
        "SELECT 1 FROM information_schema.tables WHERE table_schema = %s AND table_name = 'Roles'", (name,))


def main(reset=False, if_empty=False):
    name = settings.db_name
    if not re.fullmatch(r"\w+", name):
        sys.exit(f"Refusing: unexpected DB_NAME {name!r}")
    if reset and settings.env == "production":
        sys.exit("Refusing to --reset while APP_ENV=production. Production data is never dropped by this script.")
    scripts = [settings.database_dir / f for f in SCRIPTS]
    source = "\n".join(script.read_text(encoding="utf-8") for script in scripts)
    batch = [TARGET.sub(lambda m: m.group(1) + name, s) for s in statements(source)]
    # Safety net: never run a statement that drops, creates or switches to any database other than the target.
    if stray := [s for s in batch if any(db != name for db in NAMED.findall(s))]:
        sys.exit(f"Refusing: a statement targets another database than `{name}`:\n{stray[0][:300]}")
    conn = connect(database=None)
    with conn.cursor() as cur:
        if if_empty and not reset and is_legacy(cur, name):
            # A deploy of the Lab 3 code onto a database built by the old schema. Rebuilding wipes its data,
            # so it only happens when the operator opts in for one deploy with ALLOW_LEGACY_REBUILD=1.
            if os.getenv("ALLOW_LEGACY_REBUILD") != "1":
                conn.close()
                sys.exit(f"Database `{name}` still has the pre-Lab-3 schema (no Roles table). The new code cannot run on it.\n"
                         "Back it up, then set ALLOW_LEGACY_REBUILD=1 for one deploy to drop it and load sql/01 + sql/02.")
            print(f"ALLOW_LEGACY_REBUILD=1: replacing the pre-Lab-3 schema in `{name}`.")
            reset = True
        if has_data(cur, name) and not reset:
            conn.close()
            if if_empty:
                return print(f"Database `{name}` already initialised; skipping.")
            sys.exit(f"Database `{name}` already has data, so nothing was changed.\n"
                     "To wipe it and reload the demo data run `python -m scripts.init_db --reset` (back up first).")
        print(f"Building `{name}` from {' + '.join(SCRIPTS)} ({len(batch)} statements)...", end=" ", flush=True)
        for statement in batch:
            try:
                cur.execute(statement)
            except Exception:
                print(f"\nFailed statement:\n{statement[:400]}\n", file=sys.stderr)
                raise
        cur.execute(f"SELECT (SELECT COUNT(*) FROM `{name}`.Users) AS users, (SELECT COUNT(*) FROM `{name}`.Tickets) AS tickets")
        counts = cur.fetchone()
    conn.close()
    print(f"done\nDatabase ready: {counts['users']} users, {counts['tickets']} tickets. "
          "Demo password for every account: Password123!")


if __name__ == "__main__":
    main(reset="--reset" in sys.argv, if_empty="--if-empty" in sys.argv)
