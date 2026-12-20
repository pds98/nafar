"""Copy the processed files from the server's disk to the S3-compatible store, then free the disk.

Run once after switching NAFAR_STORAGE_BACKEND=s3 (files not copied yet keep being served from
the disk meanwhile):

    docker compose exec worker python -m tools.migrate_storage          # dry run: what would move
    docker compose exec worker python -m tools.migrate_storage --apply

Only processed files move (anonymised auditions, videos, posters): raw uploads never leave the server.
"""

import argparse
import sys
from pathlib import Path

from app.config import get_settings
from app.providers.storage import S3Storage

FOLDERS = ("anon", "clips")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--apply", action="store_true", help="really copy (default: dry run)")
    args = ap.parse_args(argv)
    s = get_settings()
    if s.storage_backend != "s3":
        print("Set NAFAR_STORAGE_BACKEND=s3 (and the NAFAR_S3_* values) first.")
        return 1
    root = Path(s.media_dir).resolve()
    files = [f for d in FOLDERS if (root / d).is_dir() for f in sorted((root / d).rglob("*")) if f.is_file()]
    total = sum(f.stat().st_size for f in files)
    print(f"{len(files)} files, {total / 1e6:.1f} MB")
    if not args.apply:
        print("Dry run: add --apply to copy them.")
        return 0
    store = S3Storage()
    for n, f in enumerate(files, 1):
        store.put(str(f.relative_to(root)), f)  # uploads, then deletes the local copy
        if n % 50 == 0:
            print(f"{n}/{len(files)}")
    print("Done.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
