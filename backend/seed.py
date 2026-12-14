"""Fictional demo data. Every person, phone number and email here is invented.

Usage:  python seed.py   (after `alembic upgrade head`)
All demo accounts use the password  demo-nafar-2027
"""

from datetime import datetime, timedelta, timezone

from sqlalchemy import select

from app.api.venues import CHECKLIST
from app.db import SessionLocal
from app.models import (
    AllocationCategory,
    CapacityStatus,
    Competition,
    CompetitionStatus,
    Course,
    CourseLevel,
    CourseStatus,
    CourseStep,
    Event,
    EventStatus,
    EventVenue,
    LiveSession,
    RelaySegment,
    Riwaya,
    Role,
    RoleAssignment,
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


def main():
    with SessionLocal() as db:
        if db.scalars(select(Event).where(Event.title.like("[DÉMO]%"))).first():
            committee = user(db, "Comité Démo", "comite@demo.nafar.test", Role.COMMITTEE)
            seeded = seed_academy(db, committee)
            db.commit()
            print("Demo data already present." + (" Added the Academy demo." if seeded else ""))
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
        db.commit()
        print(f"Seeded demo event {event.id}. Accounts *@demo.nafar.test, password {PASSWORD}")


if __name__ == "__main__":
    main()
