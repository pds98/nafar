"""Where anonymised audition files live: the local media folder or an S3-compatible bucket
(Cloudflare R2, Scaleway, AWS...). Raw uploads always stay on the local volume until anonymised:
they never leave the server with their original metadata."""

import logging
from pathlib import Path
from typing import Protocol

from app.config import get_settings

log = logging.getLogger("nafar.storage")


class Storage(Protocol):
    def put(self, key: str, local: Path) -> None:
        """Store `local` under `key`; the local file may be removed afterwards."""

    def get(self, key: str) -> bytes: ...

    def delete(self, key: str) -> None: ...


class LocalStorage:
    """Keys are paths under media_dir (the file is already there after anonymisation)."""

    def _path(self, key: str) -> Path:
        from app.services.media import abs_path
        return abs_path(key)

    def put(self, key: str, local: Path) -> None:
        dest = self._path(key)
        if dest != local.resolve():
            dest.parent.mkdir(parents=True, exist_ok=True)
            local.replace(dest)

    def get(self, key: str) -> bytes:
        return self._path(key).read_bytes()

    def delete(self, key: str) -> None:
        self._path(key).unlink(missing_ok=True)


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
            self.client.put_object(Bucket=self.bucket, Key=key, Body=f, ContentType="audio/mp4")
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


_storage: Storage | None = None


def storage() -> Storage:
    global _storage
    if _storage is None:
        _storage = S3Storage() if get_settings().storage_backend == "s3" else LocalStorage()
    return _storage


def set_storage(s: Storage | None) -> None:
    global _storage
    _storage = s
