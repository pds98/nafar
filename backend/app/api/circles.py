"""Reading the Quran together (khatm) and praying together: two separate experiences.

Anyone signed in who holds the link joins in one step: no community profile, only a first name.

- Khatm: the 30 juz are shared out automatically and evenly. Someone who joins or leaves changes
  the shares at once, but a juz already begun (or handed over by hand) always stays with its reader.
- Prayer: a meeting to pray in the same place, behind an imam who is present. The app gathers
  people; it never broadcasts nor leads the prayer.
"""
import uuid
from datetime import datetime, timedelta
from typing import Literal

from fastapi import APIRouter, Depends
from pydantic import AwareDatetime, BaseModel, Field
from sqlalchemy import Boolean, CheckConstraint, DateTime, ForeignKey, String, select
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, Session, mapped_column

from app import ratelimit
from app.api.connect import banned_from_community
from app.api.deps import Principal, current_principal
from app.db import Base, get_db
from app.errors import conflict, forbidden, not_found
from app.models import ConnectProfile, ConnectStatus, NotificationKind, User, utcnow
from app.services.notify import notify_many

router = APIRouter(tags=["circles"])

JUZ = 30
MAX_PRAYER = 300
REMIND = timedelta(minutes=20)
OVER = timedelta(hours=2)  # a prayer leaves the list two hours after its time


class Circle(Base):
    __tablename__ = "circles"
    __table_args__ = (
        CheckConstraint("kind IN ('khatm', 'prayer')", name="circle_kind"),
        CheckConstraint("kind <> 'prayer' OR starts_at IS NOT NULL", name="circle_prayer_time"),
    )
    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    kind: Mapped[str] = mapped_column(String(10))
    owner: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    body: Mapped[dict] = mapped_column(JSONB)
    starts_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    reminded: Mapped[bool] = mapped_column(Boolean, default=False, server_default="false")
    created: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


# ------------------------------------------------------------------ shared by both
def _named(text: str | None) -> str:
    """A name people can read, or "": an account opened by phone may only hold a number."""
    text = " ".join((text or "").split())
    return text[:80] if any(c.isalpha() for c in text) else ""


def _name(db: Session, p: Principal, typed: str = "") -> str:
    prof = db.get(ConnectProfile, p.id)
    name = _named(typed) or _named(prof and prof.display_name) or _named(db.get(User, p.id).full_name)
    if not name:
        raise conflict("name_needed", "Ton prénom, pour que le groupe te reconnaisse.")
    return name


def _circle(db: Session, kind: str, cid: uuid.UUID, p: Principal, *, door=False, lock=False) -> Circle:
    query = select(Circle).where(Circle.id == cid, Circle.kind == kind)
    c = db.scalar(query.with_for_update() if lock else query)
    if c is None or (not door and str(p.id) not in c.body["members"]):
        raise not_found("circle")
    return c


def _open(db: Session, p: Principal):
    if banned_from_community(db, p):
        raise forbidden("Ton accès aux groupes est suspendu.")


def _mine(db: Session, kind: str, p: Principal):
    return select(Circle).where(Circle.kind == kind, Circle.body["members"].has_key(str(p.id)))


def _tell(db: Session, c: Circle, step: str, people, by: str = "", ref: str = "", **more):
    """The bell. Never sent to the person who acted."""
    ids = [uuid.UUID(u) for u in people if u != by]
    kind = NotificationKind.INVITATION if step == "invited" else NotificationKind.REMINDER_EVENT
    params = {f"{c.kind}_id": str(c.id), "title": c.body["name"], "step": step,
              "host_name": c.body["members"].get(by or str(c.owner), "")}
    if step == "invited":
        params["invitation"] = c.kind
    notify_many(db, ids, kind, f"{c.kind}:{c.id.hex}:{ref or step}", params | more)


def _invite(db: Session, c: Circle, p: Principal, ids: list[uuid.UUID]):
    """Tell people by name; they are in only once they join."""
    ratelimit.hit("circle_invite", str(p.id), limit=60, window_s=3600)
    known = db.scalars(select(ConnectProfile.user_id).where(
        ConnectProfile.user_id.in_(ids), ConnectProfile.status == ConnectStatus.ACTIVE)).all()
    _tell(db, c, "invited", [str(u) for u in known if str(u) not in c.body["members"]], by=str(p.id))


# ------------------------------------------------------------------ khatm
class KhatmNew(BaseModel):
    name: str = Field(min_length=1, max_length=90)
    me: str = Field(default="", max_length=80)


class KhatmStep(BaseModel):
    action: Literal["join", "leave", "remove", "read", "give", "invite", "close", "again"]
    me: str = Field(default="", max_length=80)
    juz: int = Field(default=1, ge=1, le=JUZ)
    pages: int = Field(default=0, ge=0, le=40)
    done: bool = False
    to: uuid.UUID | None = None
    ids: list[uuid.UUID] = Field(default_factory=list, max_length=50)
    message: str = Field(default="", max_length=800)


def _begun(j: dict) -> bool:
    return j["done"] or j["pages"] > 0


def share_out(juz: list[dict], members: list[str]) -> list[dict]:
    """The 30 juz, evenly. Before anyone reads: runs in order (1-10, 11-20, 21-30). Afterwards only
    what is needed to even things out moves, and never a juz begun or handed over by hand."""
    juz = [dict(j) if j["done"] or j["who"] in members else {"who": None, "pages": 0, "done": False, "held": False}
           for j in juz]  # what someone finished before leaving stays read
    fixed = [j for j in juz if _begun(j) or j["held"]]
    loose = [j for j in juz if not (_begun(j) or j["held"])]
    total = {u: 0 for u in members}
    for j in fixed:
        if j["who"] in total:
            total[j["who"]] += 1
    quota = dict.fromkeys(members, 0)
    for _ in loose:  # one more to whoever has the fewest, first come first
        u = min(members, key=lambda m: total[m])
        total[u] += 1
        quota[u] += 1
    if fixed:
        left = []
        for j in loose:
            if j["who"] and quota[j["who"]] > 0:
                quota[j["who"]] -= 1
            else:
                left.append(j)
        loose = left
    turn = [u for u in members for _ in range(quota[u])]
    for j, u in zip(loose, turn, strict=True):
        j["who"] = u
    return juz


def _blank() -> list[dict]:
    return [{"who": None, "pages": 0, "done": False, "held": False} for _ in range(JUZ)]


def _khatm_view(c: Circle, p: Principal) -> dict:
    b = c.body
    return {"id": str(c.id), "me": str(p.id), "owner": str(c.owner), "name": b["name"], "phase": b["phase"],
            "round": b["round"], "message": b["message"],
            "members": [{"id": u, "name": b["members"][u]} for u in b["order"]],
            "juz": [{"n": i + 1, **{k: j[k] for k in ("who", "pages", "done")}} for i, j in enumerate(b["juz"])]}


@router.get("/khatm")
def khatms(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    rows = db.scalars(_mine(db, "khatm", p).order_by(Circle.created.desc()).limit(50))
    return [{"id": str(c.id), "name": c.body["name"], "phase": c.body["phase"], "people": len(c.body["members"]),
             "done": sum(j["done"] for j in c.body["juz"])} for c in rows]


@router.post("/khatm")
def new_khatm(data: KhatmNew, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _open(db, p)
    ratelimit.hit("circle_new", str(p.id), 30, 3600)
    me = str(p.id)
    name = _named(data.name)
    if not name:
        raise conflict("invalid_step", "Donne un nom au groupe.")
    c = Circle(kind="khatm", owner=p.id, body={
        "name": name, "phase": "open", "round": 1, "message": "", "members": {me: _name(db, p, data.me)},
        "order": [me], "juz": share_out(_blank(), [me])})
    db.add(c)
    db.commit()
    return _khatm_view(c, p)


@router.get("/khatm/{cid}/door")
def khatm_door(cid: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """What the link shows before joining: never who is inside."""
    b = (c := _circle(db, "khatm", cid, p, door=True)).body
    return {"name": b["name"], "host": b["members"].get(str(c.owner), ""), "people": len(b["members"]),
            "done": sum(j["done"] for j in b["juz"]), "open": b["phase"] == "open" and len(b["members"]) < JUZ}


@router.get("/khatm/{cid}")
def read_khatm(cid: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    return _khatm_view(_circle(db, "khatm", cid, p), p)


def _off(b: dict, uid: str) -> dict:
    """Without this person: what they finished stays read, the rest is shared out again."""
    order = [u for u in b["order"] if u != uid]
    return {**b, "order": order, "juz": share_out(b["juz"], order),
            "members": {u: n for u, n in b["members"].items() if u != uid}}


@router.post("/khatm/{cid}")
def khatm_step(cid: uuid.UUID, data: KhatmStep, p: Principal = Depends(current_principal),
               db: Session = Depends(get_db)):
    me, a = str(p.id), data.action
    c = _circle(db, "khatm", cid, p, door=a == "join", lock=True)
    b, boss = dict(c.body), p.id == c.owner
    if a in ("remove", "close", "again") and not boss:
        raise forbidden("Action réservée au responsable.")
    if a == "join":
        _open(db, p)
    if a not in ("again", "leave") and b["phase"] != "open":
        raise conflict("closed", "Cette lecture est terminée.")
    if a == "join" and me not in b["members"]:
        if len(b["members"]) >= JUZ:
            raise conflict("full", "Les 30 juz ont déjà chacun leur lecteur.")
        b["members"] = {**b["members"], me: _name(db, p, data.me)}
        b["order"] = [*b["order"], me]
        b["juz"] = share_out(b["juz"], b["order"])
    elif a in ("leave", "remove"):
        gone = me if a == "leave" else str(data.to)
        if gone == str(c.owner) or gone not in b["members"]:
            raise conflict("invalid_step", "Le responsable reste dans le groupe.")
        b = _off(b, gone)
    elif a == "read":
        j = dict(b["juz"][data.juz - 1])
        if j["who"] != me:
            raise conflict("not_yours", "Ce juz est à quelqu'un d'autre.")
        j.update(pages=max(j["pages"], data.pages), done=j["done"] or data.done)
        b["juz"] = [*b["juz"][:data.juz - 1], j, *b["juz"][data.juz:]]
        if data.done and all(x["done"] for x in b["juz"]) and not all(x["done"] for x in c.body["juz"]):
            c.body = b
            _tell(db, c, "complete", b["order"], by=me, ref=f"complete{b['round']}")
    elif a == "give":
        j, to = dict(b["juz"][data.juz - 1]), str(data.to)
        if (j["who"] != me and not boss) or to not in b["members"] or j["done"]:
            raise conflict("not_yours", "Ce juz ne peut pas être confié.")
        if to != j["who"]:
            j.update(who=to, pages=0, held=True)
            b["juz"] = [*b["juz"][:data.juz - 1], j, *b["juz"][data.juz:]]
            _tell(db, c, "given", [to], by=me, ref=f"given{b['round']}.{data.juz}", juz=data.juz)
    elif a == "invite":
        _invite(db, c, p, data.ids)
    elif a == "close":
        b.update(phase="closed", message=data.message.strip())
        c.body = b
        _tell(db, c, "closed", b["order"], by=me, ref=f"closed{b['round']}")
    elif a == "again":
        if b["phase"] != "closed" and not all(j["done"] for j in b["juz"]):
            raise conflict("invalid_step", "La lecture en cours n'est pas terminée.")
        b.update(phase="open", message="", round=b["round"] + 1, juz=share_out(_blank(), b["order"]))
        c.body = b
        _tell(db, c, "again", b["order"], by=me, ref=f"again{b['round']}")
    c.body = b
    db.commit()
    return {"left": True} if a == "leave" else _khatm_view(c, p)


# ------------------------------------------------------------------ prayer
Prayer = Literal["fajr", "dhuhr", "asr", "maghrib", "isha", "jumua", "tarawih", "eid"]
Side = Literal["men", "women"]


class PrayerNew(BaseModel):
    prayer: Prayer
    at: AwareDatetime
    place: str = Field(min_length=1, max_length=160)
    note: str = Field(default="", max_length=300)
    side: Side
    me: str = Field(default="", max_length=80)


class PrayerStep(BaseModel):
    action: Literal["join", "leave", "imam", "edit", "cancel", "invite"]
    side: Side = "men"
    me: str = Field(default="", max_length=80)
    to: uuid.UUID | None = None
    at: AwareDatetime | None = None
    place: str = Field(default="", max_length=160)
    note: str | None = Field(default=None, max_length=300)
    ids: list[uuid.UUID] = Field(default_factory=list, max_length=50)


def _when(at: datetime) -> datetime:
    if not utcnow() - timedelta(minutes=5) <= at <= utcnow() + timedelta(days=60):
        raise conflict("bad_time", "Choisis une heure à venir, dans les 60 jours.")
    return at


def _prayer_view(c: Circle, p: Principal) -> dict:
    b = c.body
    return {"id": str(c.id), "me": str(p.id), "owner": str(c.owner), "prayer": b["name"], "phase": b["phase"],
            "at": c.starts_at.isoformat(), "place": b["place"], "note": b["note"], "imam": b["imam"],
            "members": [{"id": u, "name": b["members"][u], "side": b["sides"][u]} for u in b["order"]]}


@router.get("/prayers")
def prayers(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    rows = db.scalars(_mine(db, "prayer", p).where(Circle.starts_at > utcnow() - OVER)
                      .order_by(Circle.starts_at).limit(50))
    return [{"id": str(c.id), "prayer": c.body["name"], "at": c.starts_at.isoformat(), "place": c.body["place"],
             "phase": c.body["phase"], "people": len(c.body["members"])} for c in rows]


@router.post("/prayers")
def new_prayer(data: PrayerNew, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _open(db, p)
    ratelimit.hit("circle_new", str(p.id), 30, 3600)
    me = str(p.id)
    if not data.place.strip():
        raise conflict("invalid_step", "Indique le lieu.")
    at = _when(data.at)
    c = Circle(kind="prayer", owner=p.id, starts_at=at, reminded=at - REMIND <= utcnow(), body={
        "name": data.prayer, "phase": "open", "place": data.place.strip(), "note": data.note.strip(), "imam": None,
        "members": {me: _name(db, p, data.me)}, "sides": {me: data.side}, "order": [me]})
    db.add(c)
    db.commit()
    return _prayer_view(c, p)


@router.get("/prayers/{cid}/door")
def prayer_door(cid: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    b = (c := _circle(db, "prayer", cid, p, door=True)).body
    return {"prayer": b["name"], "host": b["members"].get(str(c.owner), ""), "at": c.starts_at.isoformat(),
            "place": b["place"], "note": b["note"], "people": len(b["members"]),
            "open": b["phase"] == "open" and c.starts_at > utcnow() - OVER and len(b["members"]) < MAX_PRAYER}


@router.get("/prayers/{cid}")
def read_prayer(cid: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    return _prayer_view(_circle(db, "prayer", cid, p), p)


@router.post("/prayers/{cid}")
def prayer_step(cid: uuid.UUID, data: PrayerStep, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    me, a = str(p.id), data.action
    c = _circle(db, "prayer", cid, p, door=a == "join", lock=True)
    b, boss = dict(c.body), p.id == c.owner
    if a in ("imam", "edit", "cancel") and not boss:
        raise forbidden("Action réservée à la personne qui organise.")
    if a != "leave" and (b["phase"] != "open" or c.starts_at <= utcnow() - OVER):
        raise conflict("closed", "Ce rendez-vous est passé ou annulé.")
    if a == "join":
        _open(db, p)
        if me not in b["members"]:
            if len(b["members"]) >= MAX_PRAYER:
                raise conflict("full", "Le groupe est complet.")
            b["members"] = {**b["members"], me: _name(db, p, data.me)}
            b["order"] = [*b["order"], me]
        b["sides"] = {**b["sides"], me: data.side}
    elif a == "leave":
        if boss:
            raise conflict("invalid_step", "Annule le rendez-vous si tu ne peux plus venir.")
        for k in ("members", "sides"):
            b[k] = {u: v for u, v in b[k].items() if u != me}
        b.update(order=[u for u in b["order"] if u != me], imam=None if b["imam"] == me else b["imam"])
    elif a == "imam":
        to = str(data.to) if data.to else None
        if to and to not in b["members"]:
            raise conflict("invalid_step", "Cette personne n'est pas dans le groupe.")
        b["imam"] = to
        if to:
            _tell(db, c, "imam", [to], by=me)
    elif a == "edit":
        if data.at:
            c.starts_at = _when(data.at)
            c.reminded = c.starts_at - REMIND <= utcnow()
        b["place"] = data.place.strip() or b["place"]
        b["note"] = b["note"] if data.note is None else data.note.strip()
        _tell(db, c, "moved", b["order"], by=me, ref=f"moved{int(utcnow().timestamp())}",
              starts_at=c.starts_at.isoformat(), place=b["place"])
    elif a == "cancel":
        b["phase"] = "cancelled"
        _tell(db, c, "cancelled", b["order"], by=me)
    elif a == "invite":
        _invite(db, c, p, data.ids)
    c.body = b
    db.commit()
    return {"left": True} if a == "leave" else _prayer_view(c, p)


def remind_prayers(db: Session, limit: int = 200) -> int:
    """Worker: the bell twenty minutes before."""
    due = db.scalars(select(Circle).where(
        Circle.kind == "prayer", Circle.reminded.is_(False), Circle.starts_at <= utcnow() + REMIND)
        .order_by(Circle.starts_at).limit(limit).with_for_update(skip_locked=True)).all()
    for c in due:
        c.reminded = True
        if c.body["phase"] == "open" and c.starts_at > utcnow() - REMIND:
            _tell(db, c, "soon", c.body["order"], ref=f"soon{int(c.starts_at.timestamp())}",
                  starts_at=c.starts_at.isoformat(), place=c.body["place"])
    db.commit()
    return len(due)
