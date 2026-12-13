#!/usr/bin/env python3
"""Independent replay of a NAFAR lottery draw (algorithms nafar-lottery-v2 and v1).

Anyone can run this with a plain Python 3 install (standard library only, no NAFAR code):

    python3 verify_lottery.py https://api.example.org/allocation-runs/<run_id>
    python3 verify_lottery.py run.json            # a saved copy of that public page

It reads only the public run page (no personal data: application ids are published as
sha256 hashes) and checks, step by step:

1. the revealed seed matches the seed_hash published before registration closed, and the
   public entropy announced at commit (entropy_source) was really used;
2. the entries in the results, with their category and party size, are exactly the entries
   frozen when registration closed (entries_digest; v1 did not cover the category);
3. categories come in the published order (draw_category_order) and, within each one,
   applicants are ordered by sha256(final_seed + ":" + id_hash), where
   final_seed = sha256(seed + ":" + public_entropy);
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

ALGORITHMS = ("nafar-lottery-v1", "nafar-lottery-v2")
SELECTED = "selected"
WAITLISTED = "waitlisted"


def sha256_hex(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def verify(run: dict[str, Any], notes: list[str] | None = None) -> list[str]:
    """Return the list of problems found; an empty list means the draw replays exactly.

    Checks that could not be run are appended to `notes` (when given) rather than reported as errors.
    """
    errors: list[str] = []
    notes = notes if notes is not None else []
    version = run.get("algorithm_version")
    if version not in ALGORITHMS:
        return [f"unknown algorithm_version {version!r} (this tool replays {', '.join(ALGORITHMS)})"]
    if run.get("status") != "drawn" or not run.get("seed"):
        return ["the lottery has not been drawn yet: the seed is only revealed at the draw"]

    seed = run["seed"]
    if sha256_hex(seed) != run.get("seed_hash"):
        errors.append("seed does not match seed_hash: the revealed seed is not the one committed")
    if run.get("entropy_source") and not run.get("public_entropy"):
        errors.append("public entropy was announced at commit (entropy_source) but not used at the draw")

    results = sorted(run.get("results") or [], key=lambda r: r["rank"])
    ranks = [r["rank"] for r in results]
    if ranks != list(range(1, len(results) + 1)):
        errors.append("ranks are not 1..N without gaps or duplicates")

    # 2. Entries: the frozen digest covers the sorted lines "id_hash:category_code:party_size"
    #    (v1: "id_hash:party_size").
    if run.get("entries_digest"):
        if version == "nafar-lottery-v1":
            lines = sorted(f"{r['application_id_hash']}:{r['party_size']}" for r in results)
        else:
            lines = sorted(f"{r['application_id_hash']}:{r['category_code']}:{r['party_size']}" for r in results)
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
    order = run.get("draw_category_order")
    if order is not None:
        # Empty categories have no block, so the blocks must follow the published order as a subsequence.
        positions = [order.index(c) if c in order else -1 for c in codes]
        if -1 in positions or positions != sorted(positions):
            errors.append("categories were not drawn in the published order (draw_category_order)")
    elif version != "nafar-lottery-v1":
        errors.append("draw_category_order missing: the category order cannot be checked")
    for code, rows in blocks:
        keys = [sha256_hex(f"{final_seed}:{r['application_id_hash']}") for r in rows]
        if keys != sorted(keys):
            errors.append(f"category {code}: applicants are not in sha256(final_seed:id_hash) order")

    # 4. Outcomes, replayed first-fit against the seats left when the draw started.
    quotas = run.get("draw_quotas")
    venue_left = run.get("draw_capacity")
    if version == "nafar-lottery-v1" and venue_left is None and quotas is not None:
        # Early v1 runs did not record the venue's free seats. Quotas never exceed the approved
        # capacity, so the category limits alone decide the outcomes.
        venue_left = sum(quotas.values())
    if quotas is None or venue_left is None:
        if version == "nafar-lottery-v1":
            notes.append("this early v1 run did not record its free seats: outcomes were not replayed")
        else:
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
    if source.startswith("http://") and not source.startswith(("http://localhost", "http://127.0.0.1")):
        # Over plain HTTP anyone on the path could swap the whole page (seed, results and digests).
        raise SystemExit("Refusing a plain http:// URL: use https:// (or save the page and pass the file)")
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
    notes: list[str] = []
    errors = verify(run, notes)
    results = run.get("results") or []
    selected = sum(1 for r in results if r.get("outcome") == SELECTED)
    print(f"Run {run.get('id')} - {len(results)} entries, {selected} selected")
    if errors:
        print("FAILED:")
        for e in errors:
            print(f"  - {e}")
        return 1
    for n in notes:
        print(f"Note: {n}")
    if not run.get("public_entropy"):
        print("Note: no public entropy was mixed in; the draw relies on the committed seed alone.")
    print("OK: every check that could be run replays exactly." if notes else
          "OK: seed, entries, order, outcomes and results digest all replay exactly.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
