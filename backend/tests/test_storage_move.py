"""Local storage accepts a file from another disk (e.g. /tmp in a container, the media volume elsewhere)."""

import os
from pathlib import Path

from app.providers.storage import LocalStorage


def test_put_works_across_disks(tmp_path, monkeypatch):
    src = tmp_path / "a.m4a"
    src.write_bytes(b"sound")

    def no_rename(self, target):  # what Path.replace does across two mounts
        raise OSError(18, "Invalid cross-device link")

    monkeypatch.setattr(Path, "replace", no_rename)
    monkeypatch.setattr(os, "rename", lambda *a, **k: no_rename(None, None))
    st = LocalStorage()
    st.put("clips/test-cross-device.m4a", src)
    assert st.get("clips/test-cross-device.m4a") == b"sound"
    assert not src.exists()
    st.delete("clips/test-cross-device.m4a")
