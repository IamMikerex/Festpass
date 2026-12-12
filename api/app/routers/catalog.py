"""Read-only festival catalogue served through SQLModel on the existing MySQL tables."""
from typing import Annotated

from fastapi import APIRouter, Depends, Query
from sqlalchemy.orm import selectinload
from sqlmodel import Session, select

from ..errors import NotFound
from ..models import Festival, FestivalRead, FestivalWithTiers, Venue, mysql_session

router = APIRouter(prefix="/api/catalog", tags=["catalog (SQLModel + MySQL)"])
Db = Annotated[Session, Depends(mysql_session)]


@router.get("/festivals", response_model=list[FestivalRead])
def list_festivals(db: Db, city: str | None = None, limit: Annotated[int, Query(ge=1, le=100)] = 50):
    query = (select(Festival).join(Venue).where(Festival.status != "DRAFT")
             .options(selectinload(Festival.venue)).order_by(Festival.start_date).limit(limit))
    if city:
        query = query.where(Venue.city == city)
    return [_read(f) for f in db.exec(query).all()]


def _read(f: Festival, **extra):
    return {**f.model_dump(), "venue_name": f.venue.venue_name, "city": f.venue.city, **extra}


@router.get("/festivals/{festival_id}", response_model=FestivalWithTiers)
def get_festival(festival_id: int, db: Db):
    festival = db.exec(select(Festival).where(Festival.festival_id == festival_id, Festival.status != "DRAFT")
                       .options(selectinload(Festival.tiers), selectinload(Festival.venue))).first()
    if not festival:
        raise NotFound("Festival not found")
    return _read(festival, tiers=festival.tiers)
