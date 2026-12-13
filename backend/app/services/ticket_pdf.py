"""Printable tickets: one A4 page per seat, QR code + SMS backup code. No external PDF library.

The page uses the standard Helvetica font (WinAnsi), which covers French, English and Wolof
(à, é, ë, ñ, ó…). Arabic needs an embedded font: until then Arabic-speaking holders get the
French page, and the app shows the ticket in Arabic.
"""

from datetime import datetime
from zoneinfo import ZoneInfo

import segno

LABELS = {
    "fr": {"ticket": "Billet", "seat": "Place {n} sur {total}", "code": "Code de secours (SMS)",
           "free": "Entrée gratuite. Ce billet ne peut pas être vendu.",
           "once": "Un passage par personne. Présentez le QR ou donnez le code à l'agent.",
           "time": "Heure de Dakar (GMT)"},
    "en": {"ticket": "Ticket", "seat": "Seat {n} of {total}", "code": "Backup code (SMS)",
           "free": "Free entry. This ticket cannot be sold.",
           "once": "One entry per person. Show the QR code or give the code to the staff.",
           "time": "Dakar time (GMT)"},
    "wo": {"ticket": "Tike", "seat": "Palaas {n} ci {total}", "code": "Kod bu SMS",
           "free": "Duggu bi dafa ñàkk pey. Tike bii kenn mënu koo jaay.",
           "once": "Benn dugg ci ku nekk. Wone QR bi walla jox kod bi ku liggéey ci bunt bi.",
           "time": "Waxtu Dakar (GMT)"},
}

PAGE_W, PAGE_H = 595, 842  # A4 in points


def _text(s: str) -> str:
    raw = s.encode("cp1252", errors="replace").decode("latin-1")
    return raw.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")


def _line(x: float, y: float, size: int, text: str, bold: bool = False) -> str:
    return f"BT /{'F2' if bold else 'F1'} {size} Tf {x:.1f} {y:.1f} Td ({_text(text)}) Tj ET\n"


def _qr_ops(payload: str, x: float, y: float, size: float) -> str:
    matrix = segno.make(payload, error="m", micro=False).matrix
    n = len(matrix)
    cell = size / n
    ops = ["0 0 0 rg\n"]
    for r, row in enumerate(matrix):
        for c, dark in enumerate(row):
            if dark:
                ops.append(f"{x + c * cell:.2f} {y + (n - 1 - r) * cell:.2f} {cell:.2f} {cell:.2f} re\n")
    ops.append("f\n")
    return "".join(ops)


def _page(t: dict, lang: str) -> str:
    L = LABELS.get(lang, LABELS["fr"])
    ops = ["0.027 0.231 0.196 rg 0 772 595 70 re f\n",  # deep green band (#073B32)
           "1 1 1 rg\n", _line(48, 798, 26, "NAFAR", bold=True), _line(160, 803, 12, L["ticket"]),
           "0.031 0.102 0.141 rg\n",
           _line(48, 730, 20, t["event_title"], bold=True),
           _line(48, 704, 13, t["venue"]),
           _line(48, 684, 13, f"{t['starts_at']} - {L['time']}"),
           _line(48, 660, 13, L["seat"].format(n=t["seat_index"], total=t["party_size"]), bold=True),
           _qr_ops(t["qr_payload"], 147, 330, 300),
           "0.031 0.102 0.141 rg\n",
           _line(48, 280, 12, L["code"]),
           _line(48, 250, 28, t["backup_code"] or "-", bold=True),
           _line(48, 200, 11, L["once"]),
           _line(48, 182, 11, L["free"])]
    return "".join(ops)


def render(tickets: list[dict], lang: str) -> bytes:
    """tickets: dicts with event_title, venue, starts_at, seat_index, party_size, qr_payload, backup_code."""
    objects: list[bytes] = []

    def add(body: bytes) -> int:
        objects.append(body)
        return len(objects)

    catalog = add(b"")  # filled in below
    pages = add(b"")
    f1 = add(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")
    f2 = add(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>")
    kids = []
    for t in tickets:
        stream = _page(t, lang).encode("latin-1")
        content = add(b"<< /Length %d >>\nstream\n" % len(stream) + stream + b"endstream")
        kids.append(add((f"<< /Type /Page /Parent {pages} 0 R /MediaBox [0 0 {PAGE_W} {PAGE_H}] "
                         f"/Resources << /Font << /F1 {f1} 0 R /F2 {f2} 0 R >> >> "
                         f"/Contents {content} 0 R >>").encode()))
    objects[catalog - 1] = f"<< /Type /Catalog /Pages {pages} 0 R >>".encode()
    objects[pages - 1] = (f"<< /Type /Pages /Count {len(kids)} /Kids ["
                          + " ".join(f"{k} 0 R" for k in kids) + "] >>").encode()

    out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for i, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += f"{i} 0 obj\n".encode() + body + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode()
    out += b"".join(f"{o:010d} 00000 n \n".encode() for o in offsets)
    out += f"trailer\n<< /Size {len(objects) + 1} /Root {catalog} 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(out)


def format_start(dt: datetime) -> str:
    return dt.astimezone(ZoneInfo("Africa/Dakar")).strftime("%d/%m/%Y %H:%M")
