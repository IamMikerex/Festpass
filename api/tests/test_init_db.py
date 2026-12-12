"""init_db must only ever touch the database it was pointed at (no MySQL needed)."""
from app.config import settings
from scripts import init_db


def test_every_database_statement_is_retargeted():
    sql = "\n".join((settings.database_dir / f).read_text(encoding="utf-8") for f in init_db.SCRIPTS)
    batch = [init_db.TARGET.sub(lambda m: m.group(1) + "festpass_test", s) for s in init_db.statements(sql)]
    named = [db for s in batch for db in init_db.NAMED.findall(s)]
    assert named and set(named) == {"festpass_test"}, named  # DROP, CREATE and USE all hit the test copy


def test_trailing_comments_do_not_swallow_the_next_statement():
    sql = "INSERT INTO t VALUES (1);   -- note\nSET @x = 1;\n"
    assert list(init_db.statements(sql)) == ["INSERT INTO t VALUES (1);"[:-1], "SET @x = 1"]
