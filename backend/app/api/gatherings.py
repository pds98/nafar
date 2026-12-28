"""Private dhikr circles and live contests. Never change the broadcast when voting."""
import io
import uuid
import wave
from datetime import datetime
from typing import Literal

from fastapi import APIRouter, Depends, Request, Response
from pydantic import BaseModel, Field
from sqlalchemy import DateTime, ForeignKey, LargeBinary, String, func, select
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, Session, mapped_column

from app import ratelimit
from app.api import recitals as live
from app.api.connect import banned_from_community
from app.api.deps import Principal, current_principal
from app.db import Base, get_db
from app.errors import DomainError, conflict, forbidden, not_found
from app.models import (
    ConnectProfile,
    ConnectStatus,
    NotificationKind,
    RecitalAudience,
    RecitalGuest,
    RecitalStatus,
    SpeakRequest,
    SpeakStatus,
    User,
    utcnow,
)
from app.services.notify import notify, notify_many

router = APIRouter(tags=["gatherings"])


class Gathering(Base):
    __tablename__ = "gatherings"
    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    owner: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    recital: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("recitals.id", ondelete="CASCADE"), unique=True)
    body: Mapped[dict] = mapped_column(JSONB)
    voice: Mapped[bytes | None] = mapped_column(LargeBinary, deferred=True)
    created: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Ballot(Base):
    __tablename__ = "contest_ballots"
    session_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("gatherings.id", ondelete="CASCADE"), primary_key=True)
    voter: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    candidate: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    score: Mapped[int]
    comment: Mapped[str] = mapped_column(String(300))


def require(ok, message, code="invalid_step"):
    if not ok:
        raise conflict(code, message)


class ContestAction(BaseModel):
    action: Literal["invite", "start", "turn", "finish", "open", "close", "vote", "winner", "cancel"]
    ids: list[uuid.UUID] = Field(default_factory=list, max_length=live.MAX_ON_STAGE)
    candidate: uuid.UUID | None = None
    score: int = Field(default=5, ge=1, le=5)
    comment: str = Field(default="", max_length=300)


def _contest(db, rid, p, lock=False):
    r = live._load(db, rid, p, lock=lock)
    # Someone invited to the contest follows it before they answer.
    if not (live._inside(db, r, p) or live._open_speak(db, r, p.id)) or banned_from_community(db, p):
        raise forbidden("Rejoignez le direct pour participer.")
    return r, db.scalar(select(Gathering).where(Gathering.recital == rid))


def _accepted(db, r, body):
    # A specific invitation must have been accepted by an adult, not a prior appearance.
    requests = [uuid.UUID(x) for x in body["requests"]]
    return {str(uid) for uid in db.scalars(select(SpeakRequest.user_id).where(
        SpeakRequest.id.in_(requests), SpeakRequest.recital_id == r.id, SpeakRequest.for_minor.is_(False),
        SpeakRequest.status.in_([SpeakStatus.ON_STAGE, SpeakStatus.DONE])))
        if not live._banned(db, r, uid)}


def _invite(db, r, p, g, ids):
    """Invites two to eight adults by name, present or not: each one is told in the app, accepts on
    their own phone, and needs no place (like a Surprise guest). Until the contest starts, the
    moderation can invite more people, or invite again someone who declined."""
    adding = g is not None and g.body["phase"] == "inviting"
    require(adding or g is None or g.body["phase"] in ("winner", "cancelled"), "Un concours est déjà en cours.")
    names = dict(g.body["members"]) if adding else {}
    requests = list(g.body["requests"]) if adding else []
    require(ids and len(ids | {uuid.UUID(x) for x in names}) >= 2, "Sélectionnez au moins deux adultes.",
            "contest_needs_two")
    require(len(ids | {uuid.UUID(x) for x in names}) <= live.MAX_ON_STAGE,
            f"Au plus {live.MAX_ON_STAGE} participants.", "contest_full")
    for uid in sorted(ids):
        profile = db.get(ConnectProfile, uid)
        require(uid != r.host_id and profile and profile.status == ConnectStatus.ACTIVE
                and not live._banned(db, r, uid) and not live._is_mod(db, r, uid) and not live._is_cohost(r, uid),
                "Choisissez des membres adultes qui n'animent pas ce direct.", "contest_member_unavailable")
        req = db.scalar(select(SpeakRequest).where(SpeakRequest.recital_id == r.id, SpeakRequest.user_id == uid,
                                                   SpeakRequest.status.in_(live.OPEN_SPEAK)))
        if req is None:
            req = SpeakRequest(recital_id=r.id, user_id=uid, status=SpeakStatus.INVITED, decided_by=p.id,
                               note=live.CONTEST_NOTE)
            db.add(req)
            db.flush()
            live._invited(db, r, uid, "contest", f"stage:{req.id}")
        else:
            require(not req.for_minor, "Une demande de parole pour un enfant est ouverte.", "contest_member_unavailable")
            if req.status == SpeakStatus.PENDING:  # they asked for the stage: the invitation is the answer
                req.status, req.decided_by, req.decided_at = SpeakStatus.INVITED, p.id, utcnow()
                live._invited(db, r, uid, "contest", f"stage:{req.id}")
            if req.status == SpeakStatus.INVITED:
                req.note = live.CONTEST_NOTE
        if r.audience != RecitalAudience.PUBLIC and not live._guest(db, r, uid):
            db.add(RecitalGuest(recital_id=r.id, user_id=uid, invited_by=p.id))  # they can come back in
        if str(req.id) not in requests:
            requests.append(str(req.id))
        names[str(uid)] = profile.display_name
    if adding:
        g.body = {**g.body, "members": names, "requests": requests}
        return
    if g:
        db.delete(g)
        db.flush()
    db.add(Gathering(owner=p.id, recital=r.id, body={"phase": "inviting", "members": names, "requests": requests}))


def _turn(db, r, b, target):
    """One voice at a time: the others' microphones are muted. None: everyone's are free again."""
    speaking = db.scalars(select(SpeakRequest).where(
        SpeakRequest.recital_id == r.id, SpeakRequest.status == SpeakStatus.ON_STAGE,
        SpeakRequest.user_id.in_([uuid.UUID(x) for x in b["members"]]))).all()
    if target is not None:
        require(target in {str(x.user_id) for x in speaking}, "Cette personne n'est pas sur scène.",
                "contest_not_on_stage")
    for x in speaking:
        x.muted = target is not None and str(x.user_id) != target
    b["turn"] = target
    if target is not None and target not in b.get("passed", []):
        b["passed"] = [*b.get("passed", []), target]


@router.get("/recitals/{rid}/contest")
def contest(rid: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    r, g = _contest(db, rid, p)
    staff = live._staff(db, r, p)
    result = {"staff": staff, "me": str(p.id), "live": r.status == RecitalStatus.LIVE, "phase": "idle", "members": {}}
    if not g:
        return result
    b = g.body
    members = b["members"]
    if b["phase"] == "inviting":
        result["accepted"] = sorted(_accepted(db, r, b))
    result.update(phase=b["phase"], members=members, winner=b.get("winner"),
                  id=str(g.id), voted=db.get(Ballot, (g.id, p.id)) is not None, turn=b.get("turn"),
                  passed=b.get("passed", []),
                  eligible=not staff and str(p.id) not in members and live._inside(db, r, p))
    if staff and b["phase"] in ("voting", "closed", "winner"):
        rows = db.execute(select(Ballot.candidate, func.count(), func.avg(Ballot.score))
                          .where(Ballot.session_id == g.id).group_by(Ballot.candidate))
        result["totals"] = {str(uid): {"votes": n, "average": round(float(avg), 2)} for uid, n, avg in rows}
        result["comments"] = [{"id": str(x.candidate), "text": x.comment} for x in db.scalars(
            select(Ballot).where(Ballot.session_id == g.id, Ballot.comment != "").limit(200))]
    return result


@router.post("/recitals/{rid}/contest")
def change(rid: uuid.UUID, data: ContestAction, p: Principal = Depends(current_principal),
           db: Session = Depends(get_db)):
    r, g = _contest(db, rid, p, True)
    staff = live._staff(db, r, p)
    if data.action != "vote" and not staff:
        raise forbidden("Action réservée à la modération.")
    a = data.action
    if a in ("invite", "cancel"):  # invitations can go out before the live starts
        require(r.status in live.OPEN, "Ce direct est terminé.")
    else:
        require(r.status == RecitalStatus.LIVE, "Démarrez le direct avant le concours.", "not_live")
    if a == "invite":
        ratelimit.hit("contest_invite", str(p.id), limit=30, window_s=3600)
        _invite(db, r, p, g, set(data.ids))
    else:
        require(g is not None, "Aucun concours.")
        b = dict(g.body)
        phase = b["phase"]
        target = str(data.candidate)
        if a == "vote":
            if not live._inside(db, r, p):
                raise forbidden("Rejoignez le direct pour voter.")
            require(phase == "voting" and target in b["members"], "Vote indisponible.")
            if staff or str(p.id) in b["members"]:
                raise forbidden("Vote réservé au public.")
            require(not db.get(Ballot, (g.id, p.id)), "Vote déjà enregistré.")
            db.add(Ballot(session_id=g.id, voter=p.id, candidate=data.candidate,
                          score=data.score, comment=data.comment.strip()))
        elif a == "cancel":
            require(phase not in ("winner", "cancelled"), "Concours terminé.")
            _turn(db, r, b, None)
            b["phase"] = "cancelled"
        elif a == "start":
            require(phase == "inviting", "Les invitations sont fermées.")
            accepted = _accepted(db, r, b)
            require(len(accepted) >= 2, "Attendez deux acceptations au minimum.", "contest_needs_two")
            b["members"] = {k: v for k, v in b["members"].items() if k in accepted}
            b["phase"] = "performing"
        elif a == "turn":
            require(phase == "performing", "Les passages ne sont pas en cours.")
            _turn(db, r, b, target if data.candidate else None)
        elif a == "winner":
            require(phase == "closed" and target in b["members"] and not live._banned(db, r, data.candidate),
                    "Fermez le vote et choisissez un participant.")
            b.update(phase="winner", winner=target)
        else:
            before, after = {"finish": ("performing", "finished"), "open": ("finished", "voting"),
                             "close": ("voting", "closed")}[a]
            require(phase == before, "Cette étape a déjà changé.")
            if a == "finish":
                _turn(db, r, b, None)
            b["phase"] = after
        if phase == "inviting" and a in ("start", "cancel"):
            for req in db.scalars(select(SpeakRequest).where(
                    SpeakRequest.id.in_([uuid.UUID(x) for x in b["requests"]]),
                    SpeakRequest.status == SpeakStatus.INVITED)):
                req.status = SpeakStatus.CANCELLED
        g.body = b
    db.commit()
    return {"ok": True}


class PlanItem(BaseModel):
    """One dhikr of the group. `people`: exactly these; else `n` people, picked to even out the work;
    else everyone, including those who join later."""
    label: str = Field(min_length=1, max_length=140)
    total: int = Field(ge=1, le=1000000)
    n: int | None = Field(default=None, ge=1, le=500)
    people: list[uuid.UUID] | None = Field(default=None, min_length=1, max_length=500)


class CircleName(BaseModel):
    name: str = Field(min_length=1, max_length=90)
    my_name: str = Field(default="", max_length=80)
    size: int | None = Field(default=None, ge=1, le=500)  # how many people are expected, organizer included
    plan: list[PlanItem] = Field(default_factory=list, max_length=40)


class Formula(BaseModel):
    unit: Literal["dhikr", "juz", "hizb", "verse"] = "dhikr"
    first: int = Field(default=1, ge=1, le=6236)
    label: str = Field(min_length=1, max_length=140)
    total: int = Field(ge=1, le=1000000)
    people: list[uuid.UUID] = Field(min_length=1, max_length=500)


class EditCircle(BaseModel):
    roster: list[uuid.UUID] | None = Field(default=None, max_length=500)
    action: Literal["join", "invite", "plan", "launch", "count", "done", "close", "rank_in", "rank_out"]
    size: int | None = Field(default=None, ge=1, le=500)
    plan: list[PlanItem] = Field(default_factory=list, max_length=40)
    ids: list[uuid.UUID] = Field(default_factory=list, max_length=50)
    # done: my share was counted elsewhere (own beads, printed Quran). close: despite missing confirmations.
    anyway: bool = False
    formulas: list[Formula] = Field(default_factory=list, max_length=40)
    index: int = Field(default=0, ge=0)
    count: int = Field(default=0, ge=0)
    message: str = Field(default="", max_length=800)
    my_name: str = Field(default="", max_length=80)  # join: only when the server answered name_needed


def shares_of(total, ids, row=0):
    """Exact division: the parts add up to the total and differ by one at most. `row` moves the extra
    repetitions to other people from one dhikr to the next."""
    q, rem = divmod(total, len(ids))
    return {uid: q + int((j - row) % len(ids) < rem) for j, uid in enumerate(ids)}


def _plan(items):
    require(all(i.label.strip() for i in items), "Donnez un nom à chaque dhikr.")
    return [{"label": i.label.strip(), "total": i.total, "n": i.n,
             "people": [str(u) for u in dict.fromkeys(i.people)] if i.people else None} for i in items]


def split(plan, members):
    """Each dhikr divided on its own between its people: [{label, total, shares}]."""
    out, load = [], dict.fromkeys(members, 0)
    for i, item in enumerate(plan):
        chosen = set(item["people"] or ()) & load.keys()
        if not chosen:
            n = min(item["n"] or len(load), len(load), item["total"])
            chosen = set(sorted(load, key=load.get)[:n])
        ids = [uid for uid in load if uid in chosen]
        shares = shares_of(item["total"], ids, i)
        for uid, share in shares.items():
            load[uid] += share
        out.append({"label": item["label"], "total": item["total"], "shares": shares})
    return out


def kind_of(b):
    """Shared readings of the Quran made here before they had their own page keep their own screen."""
    return "quran" if any("starts" in t for t in b["tasks"]) else "dhikr"


def _allowed(db, p):
    if banned_from_community(db, p):
        raise DomainError(403, "connect_banned", "Your access to the community is suspended")


def _my_name(db, p, given=""):
    """The name the group sees: the community name when there is one, else the account's. No community
    profile is asked. An account made with a phone may hold no real name: never show that, ask for one."""
    profile = db.get(ConnectProfile, p.id)
    if profile:
        return profile.display_name
    user = db.get(User, p.id)
    if not any(c.isalpha() for c in user.full_name):
        given = given.strip()
        if not any(c.isalpha() for c in given):
            raise conflict("name_needed", "Tell the group your first name")
        user.full_name = given
    return user.full_name


def allocate(formulas, members):
    tasks = []
    for i, f in enumerate(formulas):
        ids = list(dict.fromkeys(str(x) for x in f.people))
        require(f.label.strip() and set(ids) <= members.keys() and f.total >= len(ids),
                "Vérifiez la formule, les personnes et le nombre de répétitions.")
        if f.unit != "dhikr":
            limit = {"juz": 30, "hizb": 60, "verse": 6236}[f.unit]
            require(len(formulas) == 1 and f.first + f.total - 1 <= limit,
                    "Choisissez une seule plage du Coran, dans les limites du texte Hafs.")
        tasks.append({"index": i, "label": f.label.strip(), "total": f.total,
                      "shares": shares_of(f.total, ids, i), "counts": {}})
        if f.unit != "dhikr":
            cursor = f.first
            starts = {}
            for uid in ids:
                starts[uid] = cursor
                cursor += tasks[-1]["shares"][uid]
            tasks[-1].update(unit=f.unit, starts=starts, label={
                "juz": "Coran · Juz", "hizb": "Coran · Hizb", "verse": "Coran · Versets"}[f.unit])
    return tasks


def _circle(db, cid, p, join=False, lock=False):
    _allowed(db, p)
    query = select(Gathering).where(Gathering.id == cid, Gathering.recital.is_(None))
    g = db.scalar(query.with_for_update() if lock else query)
    if not g or (not join and str(p.id) not in g.body["members"]):
        raise not_found("circle")
    return g


def challenge(body):
    """Disclose only voluntary scores to members. Equal percentages share a place."""
    opted = set(body.get("ranked", []))
    rows = []
    for uid, name in body["members"].items():
        if uid not in opted:
            continue
        total = sum(t["shares"].get(uid, 0) for t in body["tasks"])
        if not total:
            continue
        score = sum(t["counts"].get(uid, 0) for t in body["tasks"]) * 100 // total
        rows.append({"name": name, "score": score})
    rows.sort(key=lambda r: -r["score"])
    for i, row in enumerate(rows):
        same = i and row["score"] == rows[i-1]["score"]
        row["place"] = rows[i-1]["place"] if same else i+1
    return rows


def _board(b, owner):
    """Who does what, for everyone in the group. How far each person is stays with the organizer; the
    group's total is shown from three people on, when it no longer tells one person's count."""
    if b["phase"] == "waiting":
        waiting = [f"?{i}" for i in range(len(b["members"]) + 1, (b.get("size") or 0) + 1)]
        return {"plan": b.get("plan", []), "split": split(b.get("plan", []), [*b["members"], *waiting])}
    people = {uid for t in b["tasks"] for uid in t["shares"]}
    out = {"split": [{k: t[k] for k in ("label", "total", "shares")} for t in b["tasks"]], "taking": len(people)}
    if owner or len(people) > 2:
        out.update(said=sum(sum(t["counts"].values()) for t in b["tasks"]), finished=len(b["done"]))
    return out


def _view(g, p):
    b = g.body
    info = {**b, "id": str(g.id), "me": str(p.id), "owner": str(g.owner)}
    info["participating"] = str(p.id) in info.pop("ranked", [])
    info["challenge"] = challenge(b)
    info["kind"] = kind_of(b)
    if info["kind"] == "dhikr":
        info.update(_board(b, p.id == g.owner))
    invited = info.pop("invited", {})
    if p.id == g.owner:
        info["invited"] = invited
    else:
        # Only the organizer sees individual assignments and counters for other members.
        me = str(p.id)
        info["tasks"] = [{**t, "shares": {me: t["shares"][me]}, "counts": {me: t["counts"].get(me, 0)}}
                         for t in b["tasks"] if me in t["shares"]]
        for task in info["tasks"]:
            if "starts" in task:
                task["starts"] = {me: task["starts"][me]}
        info["done"] = [me] if me in b["done"] else []
    return info


@router.get("/dhikr")
def circles(p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _allowed(db, p)
    me = str(p.id)
    rows = db.scalars(select(Gathering).where(Gathering.recital.is_(None),
                      Gathering.body["members"].has_key(str(p.id))).order_by(Gathering.created.desc()))
    return [{"id": str(g.id), "name": g.body["name"], "phase": g.body["phase"], "kind": kind_of(g.body),
             "members": len(g.body["members"]), "mine": sum(t["shares"].get(me, 0) for t in g.body["tasks"]),
             "counted": sum(t["counts"].get(me, 0) for t in g.body["tasks"])}
            for g in rows]


@router.post("/dhikr")
def create_circle(data: CircleName, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    _allowed(db, p)
    name = _my_name(db, p, data.my_name)
    ratelimit.hit("dhikr", str(p.id), 30, 3600)
    require(data.name.strip(), "Donnez un nom au groupe.")
    g = Gathering(owner=p.id, body={"name": data.name.strip(), "phase": "waiting",
                                   "size": data.size, "plan": _plan(data.plan),
                                   "members": {str(p.id): name}, "tasks": [], "done": []})
    db.add(g)
    db.commit()
    return _view(g, p)


@router.get("/dhikr/{cid}/door")
def door(cid: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    """What someone holding the invitation sees before joining: never the members or their shares, only what
    they would have to say themselves: `share`, for `size` people."""
    g = _circle(db, cid, p, join=True)
    b, host = g.body, str(g.owner)
    info = {"name": b["name"], "host": b["members"].get(host, ""), "phase": b["phase"]}
    if b["phase"] == "waiting" and b.get("plan"):
        size, me = max(b.get("size") or 0, len(b["members"]) + 1), "?"
        ids = [*b["members"], me, *(f"?{i}" for i in range(len(b["members"]) + 2, size + 1))]
        info.update(size=size, share=[{"label": t["label"], "total": t["total"], "people": len(t["shares"]),
                                       "mine": t["shares"][me]} for t in split(b["plan"], ids) if me in t["shares"]])
    return info


def _tell_members(db, g, b, step, people):
    """The bell of the members (not the organizer). Follows their reminder preferences."""
    ids = [uuid.UUID(uid) for uid in people if uid != str(g.owner)]
    notify_many(db, ids, NotificationKind.REMINDER_EVENT, f"dhikr:{g.id.hex}:{step}", {
        "dhikr_id": str(g.id), "title": b["name"], "host_name": b["members"].get(str(g.owner), ""), "step": step})


@router.get("/dhikr/{cid}")
def read_circle(cid: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    return _view(_circle(db, cid, p), p)


@router.post("/dhikr/{cid}")
def change_circle(cid: uuid.UUID, data: EditCircle, p: Principal = Depends(current_principal),
                  db: Session = Depends(get_db)):
    me, a = str(p.id), data.action
    g = _circle(db, cid, p, join=a == "join", lock=True)
    b = dict(g.body)
    owner = p.id == g.owner
    if a in ("invite", "plan", "launch", "close") and not owner:
        raise forbidden("Action réservée au responsable.")
    if a == "join":
        require(b["phase"] == "waiting" and len(b["members"]) < 500, "Les inscriptions sont fermées.")
        new = me not in b["members"]
        b["members"] = {**b["members"], me: _my_name(db, p, data.my_name)}
        if new and len(b["members"]) == b.get("size"):  # everyone expected is in: the organizer can start
            notify(db, g.owner, NotificationKind.REMINDER_EVENT, f"dhikr:{cid.hex}:full", {
                "dhikr_id": str(cid), "title": b["name"], "step": "full"})
        b["invited"] = {uid: name for uid, name in b.get("invited", {}).items() if uid != me}
    elif a == "invite":
        require(b["phase"] == "waiting", "Les inscriptions sont fermées.")
        ratelimit.hit("dhikr_invite", me, limit=60, window_s=3600)
        waiting = b.get("invited", {})
        fresh = [uid for uid in dict.fromkeys(data.ids) if str(uid) not in b["members"] and str(uid) not in waiting]
        names = dict(db.execute(select(ConnectProfile.user_id, ConnectProfile.display_name).where(
            ConnectProfile.user_id.in_(fresh), ConnectProfile.status == ConnectStatus.ACTIVE)).all())
        require(len(b["members"]) + len(waiting) + len(names) <= 500, "500 personnes au maximum.")
        b["invited"] = {**waiting, **{str(uid): name for uid, name in names.items()}}
        notify_many(db, list(names), NotificationKind.INVITATION, f"dhikr:{cid.hex}", {
            "invitation": "dhikr", "dhikr_id": str(cid), "title": b["name"], "host_name": b["members"][me]})
    elif a == "plan":
        require(b["phase"] == "waiting", "La répartition est déjà faite.")
        require({str(u) for i in data.plan for u in i.people or ()} <= b["members"].keys(),
                "Choisissez des membres du groupe.")
        b.update(plan=_plan(data.plan), size=data.size)
    elif a == "launch":
        plan = b.get("plan", [])
        require(b["phase"] == "waiting" and (data.formulas or plan), "Ajoutez au moins une formule.")
        if data.roster is not None:
            require({str(uid) for uid in data.roster} == set(b["members"]),
                    "La liste des membres a changé. Actualisez et vérifiez les parts avant de valider.")
        tasks = allocate(data.formulas, b["members"]) if data.formulas else [
            {**t, "index": i, "counts": {}} for i, t in enumerate(split(plan, b["members"]))]
        b.update(phase="active", tasks=tasks, invited={})
        _tell_members(db, g, b, "launched", sorted({uid for t in b["tasks"] for uid in t["shares"]}))
    elif a in ("rank_in", "rank_out"):
        participants = set(b.get("ranked", []))
        if a == "rank_in":
            require(b["phase"] == "active" and any(me in t["shares"] for t in b["tasks"]),
                    "Aucune part active.")
            participants.add(me)
        else:
            participants.discard(me)
        b["ranked"] = sorted(participants)
    elif a == "count":
        require(b["phase"] == "active" and data.index < len(b["tasks"]), "Formule indisponible.")
        tasks = list(b["tasks"])
        t = dict(tasks[data.index])
        require(me in t["shares"] and data.count <= t["shares"][me], "Hors de votre part.")
        t["counts"] = {**t["counts"], me: max(t["counts"].get(me, 0), data.count)}
        tasks[data.index] = t
        b["tasks"] = tasks
    elif a == "done":
        if data.anyway and b["phase"] == "active":
            b["tasks"] = [{**t, "counts": {**t["counts"], me: t["shares"][me]}} if me in t["shares"] else t
                          for t in b["tasks"]]
        mine = [t for t in b["tasks"] if me in t["shares"]]
        require(b["phase"] == "active" and mine and all(t["counts"].get(me) == t["shares"][me] for t in mine),
                "Terminez toutes vos parts.")
        if me not in b["done"]:
            b["done"] = sorted(set(b["done"]) | {me})
            # Group events follow the organizer's reminder preferences.
            if not owner:
                complete = all(t["shares"].keys() <= set(b["done"]) for t in b["tasks"])
                notify(db, g.owner, NotificationKind.REMINDER_EVENT, f"dhikr:{cid.hex}:{p.id.hex}", {
                    "dhikr_id": str(cid), "title": b["name"], "member": b["members"][me], "complete": complete,
                })
    elif a == "close":
        everyone = all(t["shares"].keys() <= set(b["done"]) for t in b["tasks"])
        require(b["phase"] == "active" and (everyone or data.anyway), "Des confirmations manquent.")
        b.update(phase="closed", message=data.message.strip())
        _tell_members(db, g, b, "closed", b["members"])
    g.body = b
    db.commit()
    return _view(g, p)


@router.put("/dhikr/{cid}/voice")
async def voice(cid: uuid.UUID, request: Request, p: Principal = Depends(current_principal),
                db: Session = Depends(get_db)):
    pcm = bytearray()
    async for chunk in request.stream():
        if len(pcm) + len(chunk) > 960000:
            raise DomainError(413, "voice_limit", "30 secondes maximum.")
        pcm.extend(chunk)
    require(len(pcm) >= 3200 and len(pcm) % 2 == 0, "Message vocal trop court.")
    g = _circle(db, cid, p, lock=True)
    if g.owner != p.id or g.body["phase"] != "closed":
        raise forbidden("Message de clôture réservé au responsable.")
    g.voice = bytes(pcm)
    g.body = {**g.body, "voice": True}
    _tell_members(db, g, g.body, "voice", g.body["members"])
    db.commit()
    return {"ok": True}


@router.get("/dhikr/{cid}/voice")
def playback(cid: uuid.UUID, p: Principal = Depends(current_principal), db: Session = Depends(get_db)):
    g = _circle(db, cid, p)
    if not g.voice:
        raise not_found("voice")
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setparams((1, 2, 16000, 0, "NONE", "NONE"))
        w.writeframes(g.voice)
    return Response(buf.getvalue(), media_type="audio/wav", headers={"Cache-Control": "private, no-store"})
