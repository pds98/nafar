"""Fictional demo data. Every person, phone number and email here is invented.

Usage:  python seed.py   (after `alembic upgrade head`)
All demo accounts use the password  demo-nafar-2027
"""

from datetime import datetime, timedelta, timezone

from sqlalchemy import select

from app.api.connect import RULES_VERSION
from app.api.impact import CHARTER_VERSION
from app.api.venues import CHECKLIST
from app.db import SessionLocal
from app.models import (
    AllocationCategory,
    CapacityStatus,
    Competition,
    CompetitionStatus,
    ConnectProfile,
    Course,
    CourseLevel,
    CourseStatus,
    CourseStep,
    Daara,
    DaaraNeed,
    DaaraStatus,
    Event,
    EventStatus,
    EventVenue,
    LiveSession,
    MemberRole,
    NeedCategory,
    NeedStatus,
    RelaySegment,
    Riwaya,
    Role,
    RoleAssignment,
    Room,
    RoomKind,
    RoomLive,
    RoomLiveStatus,
    RoomMember,
    RoomPost,
    RubricCriterion,
    ScopeType,
    TeacherProfile,
    TeacherStatus,
    User,
    Venue,
    VenueChecklistItem,
    VenueKind,
    VenueStatus,
)
from app.security import hash_password
from app.services import academy as academy_meta

PASSWORD = "demo-nafar-2027"


def user(db, name, email, role, scope_type=ScopeType.PLATFORM, scope_id=None):
    u = db.scalars(select(User).where(User.email == email)).first()
    if u:
        return u
    u = User(full_name=name, email=email, password_hash=hash_password(PASSWORD))
    u.roles.append(RoleAssignment(role=role, scope_type=scope_type, scope_id=scope_id))
    db.add(u)
    db.flush()
    return u


def seed_academy(db, committee) -> bool:
    """Nafar Academy demo: one approved FICTIONAL teacher and two courses (one per riwaya, never mixed).

    Steps are verse references only (checked against app/data/quran_surahs.json); no text is seeded.
    """
    if db.scalars(select(Course).where(Course.title.like("[DÉMO]%"))).first():
        return False
    t = user(db, "Enseignant Démo", "enseignant@demo.nafar.test", Role.TEACHER)
    if db.get(TeacherProfile, t.id) is None:
        db.add(TeacherProfile(user_id=t.id, display_name="Oustaz Démo (fictif)",
                              bio="Enseignant fictif pour la démonstration.", riwayat=["hafs", "warsh"],
                              ijaza="Ijaza fictive (démonstration)", languages=["fr", "wo"],
                              status=TeacherStatus.APPROVED, reviewed_by=committee.id,
                              reviewed_at=datetime.now(timezone.utc)))
        db.flush()
    plans = [
        ("[DÉMO] Juz 'Amma pour débutants (Hafs)", Riwaya.HAFS, "fr", [1, 114, 113, 112, 111, 110, 109, 108]),
        ("[DÉMO] Premières sourates (Warsh)", Riwaya.WARSH, "wo", [1, 114, 113, 112]),
    ]
    for title, riwaya, lang, surahs in plans:
        c = Course(teacher_user_id=t.id, title=title, riwaya=riwaya, level=CourseLevel.BEGINNER, language=lang,
                   description="Parcours fictif pour tester l'inscription et le suivi de mémorisation.",
                   mode="Daara fictive, Thiès", min_age=6, max_age=99, max_learners=30,
                   status=CourseStatus.PUBLISHED, published_at=datetime.now(timezone.utc))
        c.steps = [CourseStep(position=i, surah=n, ayah_from=1, ayah_to=academy_meta.ayah_count(n, riwaya))
                   for i, n in enumerate(surahs)]
        db.add(c)
    db.flush()
    return True


def seed_connect(db) -> bool:
    """Nafar Connect demo: FICTIONAL profiles, a regional, a community and a family room, a few posts
    and one planned live. Nothing here shows a child."""
    if db.scalars(select(Room).where(Room.name.like("[DÉMO]%"))).first():
        return False
    now = datetime.now(timezone.utc)
    coord = user(db, "Coordination Dakar Démo", "coord@demo.nafar.test", Role.REGIONAL_COORD, ScopeType.REGION, "Dakar")
    awa = user(db, "Awa Démo", "awa@demo.nafar.test", Role.LISTENER)
    ibrahima = user(db, "Ibrahima Démo", "ibrahima@demo.nafar.test", Role.LISTENER)
    for u, name, region, country in ((coord, "Coordination Dakar (démo)", "Dakar", "SN"),
                                     (awa, "Awa (démo)", "Montréal", "CA"), (ibrahima, "Ibrahima (démo)", "Thiès", "SN")):
        if db.get(ConnectProfile, u.id) is None:
            db.add(ConnectProfile(user_id=u.id, display_name=name, region=region, country=country,
                                  adult_confirmed_at=now, rules_version=RULES_VERSION))
    rooms = [
        (Room(kind=RoomKind.REGIONAL, name="[DÉMO] Dakar", language="wo", region="Dakar", country="SN",
              is_private=False, description="Salon régional fictif de Dakar.", created_by=coord.id),
         coord, [awa, ibrahima]),
        (Room(kind=RoomKind.COMMUNITY, name="[DÉMO] Diaspora Canada", language="fr", region="Montréal", country="CA",
              is_private=False, members_can_host=True, description="Salon communautaire fictif.", created_by=awa.id),
         awa, [ibrahima]),
        (Room(kind=RoomKind.FAMILY, name="[DÉMO] Famille Fictive", language="fr", is_private=True,
              invite_code="DEMOFAMILLE", description="Salon familial fictif.", created_by=ibrahima.id),
         ibrahima, [awa]),
    ]
    for r, owner, others in rooms:
        db.add(r)
        db.flush()
        db.add(RoomMember(room_id=r.id, user_id=owner.id, role=MemberRole.OWNER))
        for o in others:
            db.add(RoomMember(room_id=r.id, user_id=o.id, role=MemberRole.MEMBER))
    dakar, diaspora, _ = (r for r, _, _ in rooms)
    db.add_all([
        RoomPost(room_id=dakar.id, author_id=coord.id, body="Bienvenue dans le salon de Dakar (message fictif).",
                 created_at=now - timedelta(hours=2)),
        RoomPost(room_id=dakar.id, author_id=ibrahima.id, body="Salam ! Qui vient à la soirée de Pikine ?",
                 created_at=now - timedelta(hours=1)),
        RoomPost(room_id=diaspora.id, author_id=awa.id, body="On se retrouve samedi pour écouter le direct ensemble.",
                 created_at=now - timedelta(minutes=30)),
        RoomLive(room_id=diaspora.id, host_id=awa.id, title="[DÉMO] Veillée de la diaspora",
                 scheduled_at=now + timedelta(days=1), status=RoomLiveStatus.SCHEDULED, provider="pending",
                 provider_ref=""),
    ])
    db.flush()
    return True


def seed_impact(db, committee) -> bool:
    """Nafar Impact demo: two FICTIONAL validated daaras with needs, one waiting for the committee.
    No child's name or photo; pledges are left to testers (simulated)."""
    if db.scalars(select(Daara).where(Daara.name.like("[DÉMO]%"))).first():
        return False
    now = datetime.now(timezone.utc)
    rep = user(db, "Représentant Daara Démo", "daara@demo.nafar.test", Role.LISTENER)
    rep2 = user(db, "Représentante Daara Démo", "daara2@demo.nafar.test", Role.LISTENER)
    common = dict(riwayat=["hafs"], languages=["wo", "ar"], charter_version=CHARTER_VERSION)
    ndiag = Daara(rep_user_id=rep.id, name="[DÉMO] Daara fictif de Ndiaganiao", region="Thiès", city="Ndiaganiao",
                  description="Daara de démonstration : cours le matin et le soir.", learners_count=60,
                  teachers_count=3, status=DaaraStatus.APPROVED, reviewed_by=committee.id, reviewed_at=now, **common)
    pire = Daara(rep_user_id=rep2.id, name="[DÉMO] Daara fictif de Pire", region="Thiès", city="Pire",
                 description="Daara de démonstration.", learners_count=120, teachers_count=5,
                 status=DaaraStatus.APPROVED, reviewed_by=committee.id, reviewed_at=now, **common)
    waiting = Daara(rep_user_id=rep2.id, name="[DÉMO] Daara fictif de Kaolack", region="Kaolack", city="Kaolack",
                    description="Demande fictive en attente du comité.", learners_count=40, teachers_count=2,
                    **common)
    db.add_all([ndiag, pire, waiting])
    db.flush()
    for d, u in ((ndiag, rep), (pire, rep2)):
        db.add(RoleAssignment(user_id=u.id, role=Role.SCHOOL_REP, scope_type=ScopeType.SCHOOL, scope_id=str(d.id),
                              granted_by=committee.id))
    opened = dict(status=NeedStatus.OPEN, reviewed_by=committee.id, reviewed_at=now, opened_at=now)
    db.add_all([
        DaaraNeed(daara_id=ndiag.id, title="[DÉMO] Lampes solaires pour les cours du soir",
                  category=NeedCategory.LIGHTING, target_xof=150000, learners_helped=60,
                  description="Dix lampes solaires (besoin fictif).", **opened),
        DaaraNeed(daara_id=ndiag.id, title="[DÉMO] Nattes neuves", category=NeedCategory.SHELTER,
                  target_xof=60000, learners_helped=60, description="Besoin fictif.", **opened),
        DaaraNeed(daara_id=pire.id, title="[DÉMO] Corans et ardoises", category=NeedCategory.BOOKS,
                  target_xof=200000, learners_helped=40, description="Besoin fictif.", **opened),
        DaaraNeed(daara_id=pire.id, title="[DÉMO] Réservoir d'eau", category=NeedCategory.WATER,
                  target_xof=250000, learners_helped=120, description="Besoin fictif en attente du comité."),
    ])
    db.flush()
    return True


def main():
    with SessionLocal() as db:
        if db.scalars(select(Event).where(Event.title.like("[DÉMO]%"))).first():
            committee = user(db, "Comité Démo", "comite@demo.nafar.test", Role.COMMITTEE)
            seeded = seed_academy(db, committee)
            connect = seed_connect(db)
            impact = seed_impact(db, committee)
            db.commit()
            print("Demo data already present." + (" Added the Academy demo." if seeded else "")
                  + (" Added the Connect demo." if connect else "")
                  + (" Added the Impact demo." if impact else ""))
            return
        org = user(db, "Organisatrice Démo", "organisatrice@demo.nafar.test", Role.ORGANIZER)
        user(db, "Organisateur Démo 2", "organisateur2@demo.nafar.test", Role.ORGANIZER)
        vm = user(db, "Gestionnaire Lieu Démo", "lieu@demo.nafar.test", Role.VENUE_MANAGER, ScopeType.REGION, "Dakar")
        coord = user(db, "Coordination Dakar Démo", "coord@demo.nafar.test", Role.REGIONAL_COORD, ScopeType.REGION, "Dakar")
        user(db, "Admin Démo", "admin@demo.nafar.test", Role.PLATFORM_ADMIN)
        user(db, "Auditeur Démo", "auditeur@demo.nafar.test", Role.LISTENER)
        committee = user(db, "Comité Démo", "comite@demo.nafar.test", Role.COMMITTEE)

        venues = [
            ("Grande salle fictive de Diamniadio", VenueKind.ARENA, "Diamniadio", 14.72, -17.18, 8000, 6000,
             {"general": 4500, "families": 1000, "accessibility": 300, "quranic_schools": 200}),
            ("Centre communautaire fictif de Pikine", VenueKind.COMMUNITY_CENTER, "Pikine", 14.75, -17.39, 400, 300,
             {"general": 240, "families": 50, "accessibility": 10}),
            ("Salle de quartier fictive de Rufisque", VenueKind.COMMUNITY_CENTER, "Rufisque", 14.71, -17.27, 150, 120,
             {"general": 100, "accessibility": 20}),
        ]
        event = Event(
            title="[DÉMO] Nuit de récitation — événement fictif",
            description="Événement de démonstration. Diffusion vidéo SIMULÉE.",
            starts_at=datetime.now(timezone.utc) + timedelta(days=30),
            registration_closes_at=datetime.now(timezone.utc) + timedelta(days=14),
            status=EventStatus.REGISTRATION_OPEN,
            created_by=org.id,
        )
        db.add(event)
        db.flush()
        names = {"general": "Grand public", "families": "Familles", "accessibility": "Accessibilité",
                 "quranic_schools": "Daaras et écoles coraniques"}
        for prio, (name, kind, city, lat, lon, maxcap, cap, quotas) in enumerate(venues):
            v = Venue(name=name, kind=kind, city=city, region="Dakar", latitude=lat, longitude=lon,
                      max_capacity=maxcap, status=VenueStatus.APPROVED, manager_user_id=vm.id, approved_by=coord.id,
                      accessibility_info="Accès de plain-pied (donnée fictive)")
            db.add(v)
            db.flush()
            for item in CHECKLIST:  # demo centres are ready (all readiness items ticked)
                db.add(VenueChecklistItem(venue_id=v.id, item=item, done=True, checked_by=vm.id,
                                          checked_at=datetime.now(timezone.utc)))
            ev = EventVenue(event_id=event.id, venue_id=v.id, approved_capacity=cap,
                            capacity_status=CapacityStatus.APPROVED, capacity_approved_by=vm.id)
            ev.categories = [AllocationCategory(code=c, name=names[c], quota_seats=q, priority=i)
                             for i, (c, q) in enumerate(quotas.items())]
            db.add(ev)
        # Main stage with a pilot Relay between three cities (fictional reciters; streaming simulated).
        media = user(db, "Régie Démo", "regie@demo.nafar.test", Role.MEDIA_TEAM, ScopeType.EVENT, str(event.id))
        live = LiveSession(event_id=event.id, title="[DÉMO] Scène principale", scheduled_at=event.starts_at,
                           created_by=media.id, provider="simulated", provider_ref="sim-demo")
        live.segments = [RelaySegment(position=i + 1, city=c, country=cc, reciter_name=f"Récitant fictif {i + 1}")
                         for i, (c, cc) in enumerate([("Dakar", "SN"), ("Saint-Louis", "SN"), ("Montréal", "CA")])]
        db.add(live)
        # Nafar Talents: an open competition with an EXAMPLE grid (to be validated by the real committee)
        # and three jurors scoped to it. No recording is seeded: auditions come from real people only.
        comp = Competition(title="[DÉMO] Concours régional de récitation", riwaya=Riwaya.HAFS,
                           description="Concours fictif pour tester les candidatures et le jury anonyme.",
                           status=CompetitionStatus.OPEN, closes_at=event.starts_at, min_age=7, max_age=25,
                           jurors_per_submission=3, created_by=committee.id)
        comp.criteria = [
            RubricCriterion(position=i, code=code, label=label, max_points=pts, weight=w)
            for i, (code, label, pts, w) in enumerate([
                ("tajwid", "Règles de tajwid (exemple)", 40, 2),
                ("makharij", "Articulation des lettres (exemple)", 30, 1),
                ("memorisation", "Mémorisation (exemple)", 20, 1),
                ("souffle", "Souffle et régularité (exemple)", 10, 1),
            ])]
        db.add(comp)
        db.flush()
        for n in (1, 2, 3):
            user(db, f"Juré Démo {n}", f"jure{n}@demo.nafar.test", Role.JUROR, ScopeType.COMPETITION, str(comp.id))
        seed_academy(db, committee)
        seed_connect(db)
        seed_impact(db, committee)
        db.commit()
        print(f"Seeded demo event {event.id}. Accounts *@demo.nafar.test, password {PASSWORD}")


if __name__ == "__main__":
    main()
