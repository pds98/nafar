"""Fictional demo content for Nafar Watch, so the video feed and Live are not empty on a test server.

    python -m tools.seed_watch_demo          (after `alembic upgrade head`)
    python -m tools.seed_watch_demo --silence   (older demo: replace its background noise by silence)

What it adds, once (it does nothing if the demo is already there):
  - four FICTIONAL talents, marked "(démo)". Nobody can sign in with these accounts;
  - eight short videos: soft moving colours and silence. No face, no voice,
    no Quranic text: a real recitation only ever comes from a real person;
  - one of them is marked "a child recites", so it is sound only, as the rules require;
  - three recitals: one on air (simulated stream), one tomorrow, one by invitation.
The videos go through the same processing as real uploads (ffmpeg, then storage).
"""

import secrets
import subprocess
import sys
import tempfile
from datetime import timedelta
from pathlib import Path

from sqlalchemy import select

from app.api.connect import CONSENT_TEXT_VERSION, RULES_VERSION
from app.config import get_settings
from app.db import SessionLocal
from app.models import (
    Clip,
    ClipCollection,
    ClipCollectionItem,
    ClipStatus,
    ConnectProfile,
    CreatorProfile,
    Follow,
    Recital,
    RecitalAudience,
    RecitalStatus,
    Riwaya,
    Role,
    RoleAssignment,
    ScopeType,
    SpeakPolicy,
    Tour,
    TourStatus,
    TourStop,
    TourStopTalent,
    User,
    utcnow,
)
from app.providers.storage import storage
from app.security import hash_password
from app.services.clips import process_pending_clips, raw_relpath
from app.services.media import abs_path

MARK = "(démo)"
SECONDS = 12

TALENTS = [
    # email, name, region, country, verified, discovered note, bio
    ("talent1@demo.nafar.test", "Moussa Diop (démo)", "Thiès", "SN", True,
     "Repéré lors d'une tournée dans les daaras de Thiès (exemple fictif).",
     "Talent fictif pour la démonstration."),
    ("talent2@demo.nafar.test", "Aïssatou Ba (démo)", "Saint-Louis", "SN", True,
     "Découverte au concours régional de Saint-Louis (exemple fictif).",
     "Talent fictive pour la démonstration."),
    ("talent3@demo.nafar.test", "Ibrahima Sarr (démo)", "Touba", "SN", False, "", "Compte de démonstration."),
    ("talent4@demo.nafar.test", "Mariama Ndiaye (démo)", "Montréal", "CA", False, "", "Diaspora, compte fictif."),
]

# title, talent index, riwaya, surah, ayah from, ayah to, a child recites, colours
CLIPS = [
    ("Al-Mulk, début (démo)", 0, Riwaya.HAFS, 67, 1, 5, False, ("073B32", "C9A45C")),
    ("Ya-Sin, premiers versets (démo)", 1, Riwaya.HAFS, 36, 1, 12, False, ("081A24", "0A4A3F")),
    ("Ar-Rahman (démo)", 2, Riwaya.WARSH, 55, 1, 13, False, ("0A4A3F", "E2C68B")),
    ("Al-Fatiha, enfant de daara (démo)", 0, Riwaya.HAFS, 1, 1, 7, True, ("073B32", "081A24")),
    ("Al-Kahf, soirée (démo)", 3, Riwaya.HAFS, 18, 1, 10, False, ("081A24", "C9A45C")),
    ("Al-Ikhlas (démo)", 1, Riwaya.HAFS, 112, 1, 4, False, ("C9A45C", "073B32")),
    ("Al-Waqi'a (démo)", 2, Riwaya.WARSH, 56, 1, 16, False, ("0A4A3F", "081A24")),
    ("Ad-Duha (démo)", 3, Riwaya.HAFS, 93, 1, 11, False, ("073B32", "DCE9E1")),
]


def _make_video(path, colours: tuple[str, str]) -> int:
    """Moving colours + silence (no voice, no noise). Returns the file size."""
    path.parent.mkdir(parents=True, exist_ok=True)
    c0, c1 = colours
    seconds = SECONDS
    subprocess.run([
        "ffmpeg", "-nostdin", "-v", "error", "-y",
        "-f", "lavfi", "-i", f"gradients=s=720x1280:c0=0x{c0}:c1=0x{c1}:speed=0.015:d={seconds}:r=24",
        "-f", "lavfi", "-i", f"anullsrc=r=44100:cl=stereo:d={seconds}",
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-preset", "veryfast", "-c:a", "aac", "-shortest",
        "-f", "mp4", str(path),
    ], check=True, timeout=300)
    return path.stat().st_size


def _silence(db) -> int:
    """Replace the sound of the demo videos made before by silence (they had a background noise)."""
    done = 0
    for clip in db.scalars(select(Clip).where(Clip.title.like(f"%{MARK}"), Clip.video_key.is_not(None))).all():
        key = clip.video_key
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / Path(key).name
            src.write_bytes(storage().get(key))
            out = Path(tmp) / ("silent-" + Path(key).name)
            if clip.audio_only:
                args = ["-f", "lavfi", "-i", f"anullsrc=r=44100:cl=mono:d={clip.duration_s or SECONDS}",
                        "-c:a", "aac", "-b:a", "32k", "-f", "mp4"]
            else:
                args = ["-i", str(src), "-f", "lavfi", "-i", "anullsrc=r=44100:cl=stereo",
                        "-map", "0:v:0", "-map", "1:a:0", "-c:v", "copy", "-c:a", "aac", "-b:a", "32k",
                        "-shortest", "-movflags", "+faststart", "-f", "mp4"]
            subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-y", *args, str(out)], check=True, timeout=300)
            storage().put(key, out)
        done += 1
    return done


SILENCED_MARK = ".demo-silenced-v1"


def silence_demo_once() -> int:
    """Run once per server (the worker calls it at start): an older demo with background noise is
    made silent without anyone having to type a command. A marker file in the media folder says it
    is done."""
    from app.services.media import media_root

    mark = media_root() / SILENCED_MARK
    if mark.exists():
        return 0
    with SessionLocal() as db:
        done = _silence(db)
    mark.parent.mkdir(parents=True, exist_ok=True)
    mark.write_text("done\n")
    return done


def _user(db, email: str, name: str) -> User:
    u = db.scalars(select(User).where(User.email == email)).first()
    if u:
        return u
    # Random password nobody knows: these demo talents cannot sign in.
    u = User(full_name=name, email=email, password_hash=hash_password(secrets.token_urlsafe(32)))
    u.roles.append(RoleAssignment(role=Role.LISTENER, scope_type=ScopeType.PLATFORM))
    db.add(u)
    db.flush()
    return u


SELECTION_TITLE = f"Coups de cœur de l'équipe {MARK}"


def _selection(db) -> None:
    """One team selection with the published demo videos (added once, also on an older demo)."""
    if db.scalars(select(ClipCollection).where(ClipCollection.title == SELECTION_TITLE)).first():
        return
    clips = db.scalars(select(Clip).where(Clip.title.like(f"%{MARK}"), Clip.status == ClipStatus.PUBLISHED)
                       .order_by(Clip.published_at.desc())).all()
    if not clips:
        return
    col = ClipCollection(title=SELECTION_TITLE, description="Sélection de démonstration (vidéos fictives).")
    db.add(col)
    db.flush()
    db.add_all(ClipCollectionItem(collection_id=col.id, clip_id=c.id, position=i) for i, c in enumerate(clips[:6]))
    db.commit()
    print("Demo team selection added.")


TOUR_TITLE = f"Tournée des daaras 2026 {MARK}"
# city, region, latitude, longitude, days ago, voices heard, talent index named (verified only)
TOUR_STOPS = [
    ("Saint-Louis", "Saint-Louis", 16.026, -16.489, 40, 6, 1),
    ("Louga", "Louga", 15.619, -16.224, 36, 3, None),
    ("Touba", "Diourbel", 14.850, -15.883, 31, 9, None),
    ("Thiès", "Thiès", 14.789, -16.926, 26, 7, 0),
    ("Kaolack", "Kaolack", 14.152, -16.073, 20, 5, None),
    ("Ziguinchor", "Ziguinchor", 12.564, -16.264, 12, 4, None),
]


def _tour(db) -> None:
    """A fictional tour with its map (added once, also on an older demo)."""
    if db.scalars(select(Tour).where(Tour.title == TOUR_TITLE)).first():
        return
    talents = [db.scalars(select(User).where(User.email == t[0])).first() for t in TALENTS]
    author = talents[0]
    if author is None:
        return
    now = utcnow()
    tour = Tour(title=TOUR_TITLE, description="Tournée fictive pour la démonstration : villes, daaras visités, "
                "voix entendues. Seuls les talents vérifiés sont nommés.", status=TourStatus.PUBLISHED,
                created_by=author.id, published_at=now)
    db.add(tour)
    db.flush()
    for i, (city, region, lat, lng, ago, heard, named) in enumerate(TOUR_STOPS, start=1):
        stop = TourStop(tour_id=tour.id, position=i, city=city, region=region, country="SN", latitude=lat,
                        longitude=lng, visited_on=(now - timedelta(days=ago)).date(), talents_found=heard,
                        summary=f"Étape fictive : daaras de {city} visités, {heard} voix écoutées.")
        db.add(stop)
        db.flush()
        if named is not None and talents[named] is not None:
            db.add(TourStopTalent(stop_id=stop.id, user_id=talents[named].id))
    db.commit()
    print("Demo tour added.")


def main() -> int:
    with SessionLocal() as db:
        if "--silence" in sys.argv[1:]:
            print(f"Demo videos now silent: {_silence(db)}.")
            return 0
        if db.scalars(select(Clip).where(Clip.title.like(f"%{MARK}"))).first():
            print("Nafar Watch demo already present.")
            _selection(db)
            _tour(db)
            return 0
        now = utcnow()
        people = []
        for email, name, region, country, verified, note, bio in TALENTS:
            u = _user(db, email, name)
            if db.get(ConnectProfile, u.id) is None:
                db.add(ConnectProfile(user_id=u.id, display_name=name, region=region, country=country,
                                      adult_confirmed_at=now, rules_version=RULES_VERSION))
            if db.get(CreatorProfile, u.id) is None:
                db.add(CreatorProfile(user_id=u.id, bio=bio, discovered_note=note,
                                      verified_at=now if verified else None))
            people.append((u, region))
        db.flush()
        for a, b in ((2, 0), (3, 0), (3, 1), (0, 1)):  # a few follows between demo talents
            db.add(Follow(follower_id=people[a][0].id, creator_id=people[b][0].id))

        for title, who, riwaya, surah, a_from, a_to, minor, colours in CLIPS:
            author, region = people[who]
            clip = Clip(author_id=author.id, title=title, description="Vidéo de démonstration : aucune voix, aucun son.",
                        riwaya=riwaya, surah=surah, ayah_from=a_from, ayah_to=a_to, region=region,
                        features_minor=minor, consent_text_version=CONSENT_TEXT_VERSION if minor else None,
                        status=ClipStatus.PROCESSING, upload_length=1, completed_at=now)
            db.add(clip)
            db.flush()
            size = _make_video(abs_path(raw_relpath(clip.id)), colours)
            clip.upload_length = clip.upload_offset = size
            clip.raw_path = raw_relpath(clip.id)
        db.commit()

        while process_pending_clips(db):  # same processing as a real upload
            pass
        clips = db.scalars(select(Clip).where(Clip.title.like(f"%{MARK}"))).all()
        for i, clip in enumerate(sorted(clips, key=lambda c: c.title)):
            if clip.status == ClipStatus.PENDING_REVIEW:
                clip.status, clip.reviewed_at = ClipStatus.PUBLISHED, now
                clip.published_at = now - timedelta(hours=i * 5)
        failed = [c.title for c in clips if c.status != ClipStatus.PUBLISHED]

        simulated = get_settings().streaming_simulated
        db.add_all([
            Recital(host_id=people[0][0].id, title="Veillée Al-Mulk entre amis (démo)",
                    description="Récital de démonstration. Son simulé (tonalité de test).",
                    scheduled_at=now - timedelta(minutes=20), riwaya=Riwaya.HAFS,
                    audience=RecitalAudience.PUBLIC, capacity=200, speak_policy=SpeakPolicy.REQUEST,
                    status=RecitalStatus.LIVE if simulated else RecitalStatus.SCHEDULED,
                    provider="simulated" if simulated else None,
                    provider_ref=f"sim-{secrets.token_hex(6)}" if simulated else None,
                    started_at=now - timedelta(minutes=15) if simulated else None),
            Recital(host_id=people[1][0].id, title="Soirée Ya-Sin de Saint-Louis (démo)",
                    description="Récital fictif, demain soir.", scheduled_at=now + timedelta(days=1),
                    riwaya=Riwaya.HAFS, audience=RecitalAudience.FOLLOWERS, capacity=500,
                    speak_policy=SpeakPolicy.INVITED),
            Recital(host_id=people[3][0].id, title="Cercle familial Montréal (démo)",
                    description="Sur invitation, code DEMO2027.", scheduled_at=now + timedelta(days=2),
                    riwaya=Riwaya.HAFS, audience=RecitalAudience.INVITE, invite_code="DEMO2027",
                    capacity=30, speak_policy=SpeakPolicy.REQUEST),
        ])
        db.commit()
        _selection(db)
        _tour(db)
        print(f"Nafar Watch demo added: {len(TALENTS)} talents, {len(clips) - len(failed)} videos, 3 recitals.")
        if failed:
            print("Not processed: " + ", ".join(failed), file=sys.stderr)
            return 1
        return 0


if __name__ == "__main__":
    sys.exit(main())
