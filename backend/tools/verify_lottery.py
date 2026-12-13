#!/usr/bin/env python3
"""Independent replay of a NAFAR lottery draw (algorithm nafar-lottery-v1).

Anyone can run this with a plain Python 3 install (standard library only, no NAFAR code):

    python3 verify_lottery.py https://api.example.org/allocation-runs/<run_id>
    python3 verify_lottery.py run.json            # a saved copy of that public page

It reads only the public run page (no personal data: application ids are published as
sha256 hashes) and checks, step by step:

1. the revealed seed matches the seed_hash published before registration closed;
2. the entries in the results are exactly the entries frozen when registration closed
   (entries_digest);
3. within each category, applicants are ordered by sha256(final_seed + ":" + id_hash),
   where final_seed = sha256(seed + ":" + public_entropy);
4. every outcome follows first-fit: a party is selected if its whole size still fits both
   the seats left in its category (draw_quotas) and in the venue (draw_capacity);
5. results_digest matches the published lines.

Exit code 0 when everything matches, 1 otherwise. An applicant can find their own line with
sha256 of their application id (shown in the app).
"""
from __future__ import annotations

import hashlib
import json
import sys
import urllib.request
from typing import Any

ALGORITHM_VERSION = "nafar-lottery-v1"
SELECTED = "selected"
WAITLISTED = "waitlisted"


def sha256_hex(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def verify(run: dict[str, Any]) -> list[str]:
    """Return the list of problems found; an empty list means the draw replays exactly."""
    errors: list[str] = []
    if run.get("algorithm_version") != ALGORITHM_VERSION:
        return [f"unknown algorithm_version {run.get('algorithm_version')!r} (this tool replays {ALGORITHM_VERSION})"]
    if run.get("status") != "drawn" or not run.get("seed"):
        return ["the lottery has not been drawn yet: the seed is only revealed at the draw"]

    seed = run["seed"]
    if sha256_hex(seed) != run.get("seed_hash"):
        errors.append("seed does not match seed_hash: the revealed seed is not the one committed")

    results = sorted(run.get("results") or [], key=lambda r: r["rank"])
    ranks = [r["rank"] for r in results]
    if ranks != list(range(1, len(results) + 1)):
        errors.append("ranks are not 1..N without gaps or duplicates")

    # 2. Entries: the frozen digest covers the sorted lines "application_id_hash:party_size".
    if run.get("entries_digest"):
        lines = sorted(f"{r['application_id_hash']}:{r['party_size']}" for r in results)
        if sha256_hex("\n".join(lines)) != run["entries_digest"]:
            errors.append("entries_digest does not match the entries in the results (entries added or removed)")
    else:
        errors.append("no entries_digest: entries were not frozen when registration closed")

    # 3. Order. Categories are drawn one after another, so each one must be a single block of ranks.
    final_seed = sha256_hex(f"{seed}:{run.get('public_entropy') or ''}")
    blocks: list[tuple[str, list[dict[str, Any]]]] = []
    for r in results:
        if blocks and blocks[-1][0] == r["category_code"]:
            blocks[-1][1].append(r)
        else:
            blocks.append((r["category_code"], [r]))
    codes = [code for code, _ in blocks]
    if len(codes) != len(set(codes)):
        errors.append("a category appears in more than one block of ranks")
    for code, rows in blocks:
        keys = [sha256_hex(f"{final_seed}:{r['application_id_hash']}") for r in rows]
        if keys != sorted(keys):
            errors.append(f"category {code}: applicants are not in sha256(final_seed:id_hash) order")

    # 4. Outcomes, replayed first-fit against the seats left when the draw started.
    quotas = run.get("draw_quotas")
    venue_left = run.get("draw_capacity")
    if quotas is None or venue_left is None:
        errors.append("draw_quotas or draw_capacity missing: outcomes cannot be replayed")
    else:
        left = dict(quotas)
        for r in results:
            code, size = r["category_code"], r["party_size"]
            if code not in left:
                errors.append(f"rank {r['rank']}: category {code} has no recorded quota")
                continue
            fits = size <= left[code] and size <= venue_left
            expected = SELECTED if fits else WAITLISTED
            if r["outcome"] != expected:
                errors.append(f"rank {r['rank']}: outcome {r['outcome']} but the replay gives {expected}")
            if fits:
                left[code] -= size
                venue_left -= size

    # 5. Published results digest.
    digest_lines = [
        f"{r['rank']}:{r['application_id_hash']}:{r['category_code']}:{r['party_size']}:{r['outcome']}"
        for r in results
    ]
    if sha256_hex("\n".join(digest_lines)) != run.get("results_digest"):
        errors.append("results_digest does not match the published results")
    return errors


def load(source: str) -> dict[str, Any]:
    if source.startswith(("https://", "http://")):
        req = urllib.request.Request(source, headers={"Accept": "application/json"})
        with urllib.request.urlopen(req, timeout=30) as resp:  # noqa: S310 (the user chooses the URL)
            return json.load(resp)
    with open(source, encoding="utf-8") as fh:
        return json.load(fh)


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__)
        return 2
    run = load(argv[1])
    errors = verify(run)
    results = run.get("results") or []
    selected = sum(1 for r in results if r.get("outcome") == SELECTED)
    print(f"Run {run.get('id')} - {len(results)} entries, {selected} selected")
    if errors:
        print("FAILED:")
        for e in errors:
            print(f"  - {e}")
        return 1
    print("OK: seed, entries, order, outcomes and results digest all replay exactly.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
