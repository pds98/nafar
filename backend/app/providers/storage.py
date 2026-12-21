"""Where processed files live (anonymised auditions, videos, posters, highlights).

Interchangeable: the server's own disk ("local", the default: free, nothing to set up) or any
S3-compatible store ("s3": MinIO or Garage self-hosted, or a provider) when the disk gets small.
Switching is one setting: files already on disk keep being read from there (see S3Storage.get), and
`python -m tools.migrate_storage` copies them to the bucket. Raw uploads always stay on the local
volume until processed: they never leave the server with their original metadata."""

import logging
import mimetypes
import shutil
from pathlib import Path
from typing import Protocol

from app.config import get_settings

log = logging.getLogger("nafar.storage")


class Storage(Protocol):
    def put(self, key: str, local: Path) -> None:
        """Store `local` under `key`; the local file may be removed afterwards."""

    def get(self, key: str) -> bytes: ...

    def delete(self, key: str) -> None: ...

    def local_path(self, key: str) -> Path | None:
        """The file on this server's disk, when the store is the disk (served directly)."""

    def temporary_url(self, key: str, content_type: str, expires_s: int) -> str:
        """A short-lived link for players (stores that are not the disk)."""


class LocalStorage:
    """Keys are paths under media_dir (the file is already there after anonymisation)."""

    def _path(self, key: str) -> Path:
        from app.services.media import abs_path
        return abs_path(key)

    def put(self, key: str, local: Path) -> None:
        dest = self._path(key)
        if dest != local.resolve():
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(local, dest)  # a rename on the same disk, a copy when the file comes from /tmp

    def get(self, key: str) -> bytes:
        return self._path(key).read_bytes()

    def delete(self, key: str) -> None:
        self._path(key).unlink(missing_ok=True)

    def local_path(self, key: str) -> Path | None:
        return self._path(key)

    def temporary_url(self, key: str, content_type: str, expires_s: int) -> str:
        raise NotImplementedError("local files are served directly")


class S3Storage:
    def __init__(self, client=None):
        s = get_settings()
        self.bucket = s.s3_bucket
        if client is None:
            import boto3
            from botocore.config import Config
            client = boto3.client("s3", endpoint_url=s.s3_endpoint_url or None, region_name=s.s3_region,
                                  aws_access_key_id=s.s3_access_key_id, aws_secret_access_key=s.s3_secret_access_key,
                                  config=Config(retries={"max_attempts": 3}, connect_timeout=5, read_timeout=30))
        self.client = client

    def put(self, key: str, local: Path) -> None:
        with open(local, "rb") as f:
            ctype = mimetypes.guess_type(key)[0] or "application/octet-stream"
            if key.endswith(".m4a"):
                ctype = "audio/mp4"
            self.client.put_object(Bucket=self.bucket, Key=key, Body=f, ContentType=ctype)
        local.unlink(missing_ok=True)

    def get(self, key: str) -> bytes:
        try:
            return self.client.get_object(Bucket=self.bucket, Key=key)["Body"].read()
        except Exception as e:  # noqa: BLE001 - botocore's NoSuchKey; files kept locally before the switch
            if getattr(e, "response", {}).get("Error", {}).get("Code") in ("NoSuchKey", "404") \
                    or isinstance(e, KeyError):
                local = LocalStorage()
                if local._path(key).exists():
                    return local.get(key)
            raise

    def delete(self, key: str) -> None:
        self.client.delete_object(Bucket=self.bucket, Key=key)
        LocalStorage().delete(key)  # a copy kept from before the switch to the bucket

    def local_path(self, key: str) -> Path | None:
        """Files written before the switch to the bucket are still served from the disk."""
        local = LocalStorage()._path(key)
        return local if local.is_file() else None

    def temporary_url(self, key: str, content_type: str, expires_s: int) -> str:
        return self.client.generate_presigned_url("get_object", Params={
            "Bucket": self.bucket, "Key": key, "ResponseContentType": content_type}, ExpiresIn=expires_s)


_storage: Storage | None = None


def storage() -> Storage:
    global _storage
    if _storage is None:
        _storage = S3Storage() if get_settings().storage_backend == "s3" else LocalStorage()
    return _storage


def set_storage(s: Storage | None) -> None:
    global _storage
    _storage = s
