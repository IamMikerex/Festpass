"""
SQLModel layer (read-only ORM view of the MySQL tables).

`Venue`, `Festival` and `TicketTier` map the MySQL tables created by sql/01_schema_ddl.sql (never by
SQLModel, so the triggers, CHECKs and views stay in charge). Used by routers/catalog.py.
All FestPass data lives in MySQL; there is no SQLite or in-memory store.
"""
from datetime import date, datetime
from decimal import Decimal
from urllib.parse import quote_plus

from sqlmodel import Field, Relationship, Session, SQLModel, create_engine

from .config import settings
from .db import _TZ

# ---------------------------------------------------------------- MySQL (existing FestPass tables)
mysql_engine = create_engine(
    f"mysql+pymysql://{quote_plus(settings.db_user)}:{quote_plus(settings.db_password)}"
    f"@{settings.db_host}:{settings.db_port}/{settings.db_name}?charset=utf8mb4",
    pool_pre_ping=True, connect_args={"init_command": f"SET time_zone = '{_TZ}'"},
)


class Venue(SQLModel, table=True):
    __tablename__ = "Venues"
    venue_id: int | None = Field(default=None, primary_key=True)
    venue_name: str
    city: str
    festivals: list["Festival"] = Relationship(back_populates="venue")


class Festival(SQLModel, table=True):
    __tablename__ = "Festivals"
    festival_id: int | None = Field(default=None, primary_key=True)
    organizer_id: int
    venue_id: int = Field(foreign_key="Venues.venue_id")
    name: str
    start_date: date
    end_date: date
    daily_capacity: int
    min_age: int
    status: str
    venue: Venue | None = Relationship(back_populates="festivals")
    tiers: list["TicketTier"] = Relationship(back_populates="festival")


class TicketTier(SQLModel, table=True):
    __tablename__ = "TicketTiers"
    tier_id: int | None = Field(default=None, primary_key=True)
    festival_id: int = Field(foreign_key="Festivals.festival_id")
    tier_name: str
    price: Decimal
    quota: int
    max_per_order: int
    sale_start: datetime
    sale_end: datetime
    festival: Festival | None = Relationship(back_populates="tiers")


class TierRead(SQLModel):
    tier_id: int
    tier_name: str
    price: float
    quota: int
    max_per_order: int
    sale_start: datetime
    sale_end: datetime


class FestivalRead(SQLModel):
    festival_id: int
    name: str
    venue_name: str
    city: str
    start_date: date
    end_date: date
    daily_capacity: int
    min_age: int
    status: str


class FestivalWithTiers(FestivalRead):
    tiers: list[TierRead] = []


def mysql_session():
    with Session(mysql_engine) as session:
        yield session
