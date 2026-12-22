"""Fictional demo content for Nafar Watch, so the video feed and Live are not empty on a test server.

    python -m tools.seed_watch_demo          (after `alembic upgrade head`)
    python -m tools.seed_watch_demo --silence   (older demo: replace its background noise by silence)
    python -m tools.seed_watch_demo --remove-lives   (older demo: remove its fictional recitals)

What it adds, once (it does nothing if the demo is already there):
  - four FICTIONAL talents, marked "(démo)". Nobody can sign in with these accounts;
  - three example videos: a slow move into an illustration, and silence. No face, no voice, no
    Quranic text in the picture: a real recitation only ever comes from a real person. They stay in
    the feed and on the Talents page, after the videos real people post;
  - an older demo (eight videos of moving colours) is replaced by these three;
  - no recital: Live only shows the recitals real people create.
The videos go through the same processing as real uploads (ffmpeg, then storage).
"""

import secrets
import subprocess
import sys
import tempfile
from datetime import timedelta
from pathlib import Path

from sqlalchemy import select

from app.api.connect import RULES_VERSION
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
    Riwaya,
    Role,
    RoleAssignment,
    ScopeType,
    Tour,
    TourStatus,
    TourStop,
    TourStopTalent,
    User,
    utcnow,
)
from app.providers.storage import storage
from app.security import hash_password
from app.services.clips import delete_clip_files, process_pending_clips, raw_relpath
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

PICTURES = Path(__file__).parent / "demo"  # illustrations made for NAFAR: nobody recognisable, no child

# title, talent index, riwaya, surah, ayah from, ayah to, picture, description
CLIPS = [
    ("Al-Fatiha, récitation du soir (démo)", 0, Riwaya.HAFS, 1, 1, 7, "reciter.jpg",
     "Exemple : un récitant seul face au micro, filmé de dos."),
    ("Al-Ikhlas, un matin à la daara (démo)", 1, Riwaya.HAFS, 112, 1, 4, "daara.jpg",
     "Exemple : les tablettes de la daara, avant la leçon."),
    ("Ad-Duha, veillée sous le grand arbre (démo)", 3, Riwaya.HAFS, 93, 1, 11, "gathering.jpg",
     "Exemple : une veillée de récitation, tout le quartier réuni."),
]


def _make_video(path, picture: Path) -> int:
    """A slow move into a picture + silence (no voice, no noise). Returns the file size."""
    path.parent.mkdir(parents=True, exist_ok=True)
    seconds, fps = SECONDS, 24
    zoom = (f"scale=1440:2560,zoompan=z='1+0.12*on/{seconds * fps}':x='(iw-iw/zoom)/2':y='(ih-ih/zoom)/2'"
            f":d={seconds * fps}:s=720x1280:fps={fps}")
    subprocess.run([
        "ffmpeg", "-nostdin", "-v", "error", "-y", "-i", str(picture),
        "-f", "lavfi", "-i", f"anullsrc=r=44100:cl=stereo:d={seconds}", "-vf", zoom,
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-preset", "veryfast", "-c:a", "aac", "-shortest",
        "-f", "mp4", str(path),
    ], check=True, timeout=300)
    return path.stat().st_size


def _demo_clips(db) -> list[Clip]:
    """The demo videos still there. Only the demo accounts' own: never a real person's video."""
    authors = select(User.id).where(User.email.like("%@demo.nafar.test"))
    return list(db.scalars(select(Clip).where(Clip.author_id.in_(authors), Clip.title.like(f"%{MARK}"),
                                              Clip.status != ClipStatus.REMOVED)).all())


def _remove_older_clips(db) -> int:
    """Older demos had eight videos of moving colours: the three examples replace them."""
    titles = {c[0] for c in CLIPS}
    old = [c for c in _demo_clips(db) if c.title not in titles]
    for clip in old:
        clip.status, clip.status_reason = ClipStatus.REMOVED, "older_demo"
        delete_clip_files(db, clip)
    db.commit()
    return len(old)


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


def _remove_lives(db) -> int:
    """Older demos also added three fictional recitals: Live must only show the real ones."""
    hosts = select(User.id).where(User.email.like("%@demo.nafar.test"))
    rows = db.scalars(select(Recital).where(Recital.host_id.in_(hosts), Recital.title.like(f"%{MARK}"))).all()
    for r in rows:
        db.delete(r)
    db.commit()
    return len(rows)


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
    col = db.scalars(select(ClipCollection).where(ClipCollection.title == SELECTION_TITLE)).first()
    if col is not None and db.scalars(select(ClipCollectionItem.clip_id).join(
            Clip, Clip.id == ClipCollectionItem.clip_id).where(
            ClipCollectionItem.collection_id == col.id, Clip.status == ClipStatus.PUBLISHED)).first():
        return
    clips = db.scalars(select(Clip).where(Clip.title.like(f"%{MARK}"), Clip.status == ClipStatus.PUBLISHED)
                       .order_by(Clip.published_at.desc())).all()
    if not clips:
        return
    if col is None:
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
        if "--remove-lives" in sys.argv[1:]:
            print(f"Demo recitals removed: {_remove_lives(db)}.")
            return 0
        if "--silence" in sys.argv[1:]:
            print(f"Demo videos now silent: {_silence(db)}.")
            return 0
        if n := _remove_older_clips(db):
            print(f"Older demo videos removed: {n}.")
        if _demo_clips(db):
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
            if db.get(Follow, (people[a][0].id, people[b][0].id)) is None:
                db.add(Follow(follower_id=people[a][0].id, creator_id=people[b][0].id))

        for title, who, riwaya, surah, a_from, a_to, picture, description in CLIPS:
            author, region = people[who]
            clip = Clip(author_id=author.id, title=title, description=f"{description} Vidéo de démonstration, sans son.",
                        riwaya=riwaya, surah=surah, ayah_from=a_from, ayah_to=a_to, region=region,
                        in_talents=True, status=ClipStatus.PROCESSING, upload_length=1, completed_at=now)
            db.add(clip)
            db.flush()
            size = _make_video(abs_path(raw_relpath(clip.id)), PICTURES / picture)
            clip.upload_length = clip.upload_offset = size
            clip.raw_path = raw_relpath(clip.id)
        db.commit()

        while process_pending_clips(db):  # same processing as a real upload
            pass
        clips = _demo_clips(db)
        for i, clip in enumerate(sorted(clips, key=lambda c: c.title)):
            if clip.status == ClipStatus.PENDING_REVIEW:
                clip.status, clip.reviewed_at = ClipStatus.PUBLISHED, now
                clip.published_at = now - timedelta(hours=i * 5)
        failed = [c.title for c in clips if c.status != ClipStatus.PUBLISHED]

        db.commit()
        _selection(db)
        _tour(db)
        print(f"Nafar Watch demo added: {len(TALENTS)} talents, {len(clips) - len(failed)} videos.")
        if failed:
            print("Not processed: " + ", ".join(failed), file=sys.stderr)
            return 1
        return 0


if __name__ == "__main__":
    sys.exit(main())
