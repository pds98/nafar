"""One canonical phone format everywhere: E.164 (+<country><number>).

Every phone entering the API goes through normalize_phone, so '221 77-000 00 09',
'00221770000009' and '+221770000009' are the same identity and the same rate-limit key.
"""

import re
from typing import Annotated

from pydantic import BeforeValidator

DEFAULT_COUNTRY_CODE = "+221"
_E164 = re.compile(r"^\+[1-9][0-9]{7,14}$")


def normalize_phone(raw: str) -> str:
    if not isinstance(raw, str):
        raise ValueError("phone must be a string")
    s = re.sub(r"[\s\-().]", "", raw.strip())
    if s.startswith("00"):
        s = "+" + s[2:]
    elif not s.startswith("+"):
        if len(s) == 9 and s[0] in "73":
            s = DEFAULT_COUNTRY_CODE + s  # Senegalese national number (77…, 78…, 76…, 70…, 75…, 33…)
        else:
            s = "+" + s  # already carries its country code, e.g. 221771234567
    if not _E164.match(s):
        raise ValueError("phone must be an international number, e.g. +221771234567")
    return s


Phone = Annotated[str, BeforeValidator(normalize_phone)]


def looks_like_phone(identifier: str) -> bool:
    return "@" not in identifier
