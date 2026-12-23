"""SMS texts in every app language (fr, en, ar, wo).

Each outbox row stores a template id and its parameters; the text is rendered at dispatch time
in the recipient's language (the account's `preferred_language`, or the `lang` stored with a
code sent to a number that has no account yet). Unknown languages fall back to French.

To add a language (Pulaar, Serer, ...): add its code to `LANGUAGES` and one string per template.
`tests/test_sms_templates.py` fails until every template exists in every language.

Wolof texts are drafts and need review by a native speaker, like the app's `app_wo.arb`.
Arabic SMS are sent as UCS-2 (70 characters per segment): keep them short.
"""

LANGUAGES = ("fr", "en", "ar", "wo")
DEFAULT_LANGUAGE = "fr"

TEMPLATES: dict[str, dict[str, str]] = {
    "sign_in_code": {
        "fr": "NAFAR : votre code de connexion est {code}. Ne le partagez avec personne.",
        "en": "NAFAR: your sign-in code is {code}. Do not share it with anyone.",
        "ar": "نفر: رمز الدخول هو {code}. لا تشاركه مع أحد.",
        "wo": "NAFAR : sa kood bu duggu mooy {code}. Bul ko jox kenn.",
    },
    "password_reset_code": {
        "fr": "NAFAR : votre code pour changer de mot de passe est {code}. Ne le partagez avec personne.",
        "en": "NAFAR: your code to change your password is {code}. Do not share it with anyone.",
        "ar": "نفر: رمز تغيير كلمة المرور هو {code}. لا تشاركه مع أحد.",
        "wo": "NAFAR : sa kood ngir soppi baatujàll mooy {code}. Bul ko jox kenn.",
    },
    "assisted_registration_code": {
        "fr": "NAFAR : code {code} pour confirmer votre inscription au guichet. Ne le donnez qu'à l'agent NAFAR.",
        "en": "NAFAR: code {code} to confirm your registration at the desk. Only give it to the NAFAR agent.",
        "ar": "نفر: الرمز {code} لتأكيد تسجيلك في الشباك. أعطه لموظف نفر فقط.",
        "wo": "NAFAR : kood {code} ngir dëggal sa bind ci guichet bi. Joxal ko rekk ligeeykatu NAFAR bi.",
    },
    "application_received": {
        "fr": "NAFAR : votre demande pour « {event} » est bien enregistrée. Le tirage au sort est équitable.",
        "en": "NAFAR: your request for \"{event}\" is registered. Seats are allocated by a fair draw.",
        "ar": "نفر: تم تسجيل طلبك لـ «{event}». توزيع الأماكن بقرعة عادلة.",
        "wo": "NAFAR : sa laaj ngir « {event} » bind nanu ko. Tegtal bi dafa jub.",
    },
    "seat_offered": {
        "fr": "NAFAR : une place vous est proposée pour « {event} ». Confirmez avant le {deadline} dans l'appli.",
        "en": "NAFAR: a seat is offered to you for \"{event}\". Confirm in the app before {deadline}.",
        "ar": "نفر: لديك مكان في «{event}». أكّد في التطبيق قبل {deadline}.",
        "wo": "NAFAR : am nga palaas ci « {event} ». Dëggalal ko ci appli bi balaa {deadline}.",
    },
    "reservation_confirmed": {
        "fr": "NAFAR : réservation confirmée ({seats} place(s)). Code d'entrée : {code} (un passage par personne). "
              "Billet aussi dans l'appli.",
        "en": "NAFAR: booking confirmed ({seats} seat(s)). Entry code: {code} (one entry per person). "
              "Ticket also in the app.",
        "ar": "نفر: تم تأكيد الحجز ({seats} مكان). رمز الدخول: {code} (دخول واحد لكل شخص). التذكرة أيضًا في التطبيق.",
        "wo": "NAFAR : sa palaas dëggu na ({seats}). Kod bu duggu : {code} (benn dugg ci ku nekk). "
              "Sa tikke itam mu ngi ci appli bi.",
    },
    "offer_expired": {
        "fr": "NAFAR : le délai de confirmation est passé, la place a été proposée à une autre personne.",
        "en": "NAFAR: the confirmation deadline has passed; the seat was offered to someone else.",
        "ar": "نفر: انتهت مهلة التأكيد، وأُعطي المكان لشخص آخر.",
        "wo": "NAFAR : waxtu dëggal bi jàll na, palaas bi jox nanu ko keneen.",
    },
    "waitlisted": {
        "fr": "NAFAR : vous êtes sur la liste d'attente pour « {event} ». Nous vous écrirons si une place se libère.",
        "en": "NAFAR: you are on the waiting list for \"{event}\". We will text you if a seat opens up.",
        "ar": "نفر: أنت في قائمة الانتظار لـ «{event}». سنراسلك إن توفر مكان.",
        "wo": "NAFAR : yaa ngi ci lim bu xaar ngir « {event} ». Dinanu la bind su palaas amee.",
    },
    "event_cancelled": {
        "fr": "NAFAR : « {event} » est annulé. Motif : {reason}",
        "en": "NAFAR: \"{event}\" is cancelled. Reason: {reason}",
        "ar": "نفر: أُلغي «{event}». السبب: {reason}",
        "wo": "NAFAR : « {event} » neenal nanu ko. Lu tax : {reason}",
    },
    "event_postponed": {
        "fr": "NAFAR : « {event} » est reporté au {new_starts_at}. Votre place reste valable. Motif : {reason}",
        "en": "NAFAR: \"{event}\" is postponed to {new_starts_at}. Your seat remains valid. Reason: {reason}",
        "ar": "نفر: أُجّل «{event}» إلى {new_starts_at}. مكانك محفوظ. السبب: {reason}",
        "wo": "NAFAR : « {event} » dañu ko yóbbu {new_starts_at}. Sa palaas mu ngi fi rekk. Lu tax : {reason}",
    },
    "emergency_alert": {
        "fr": "NAFAR ALERTE « {event} » : {message}",
        "en": "NAFAR ALERT \"{event}\": {message}",
        "ar": "تنبيه نفر «{event}»: {message}",
        "wo": "NAFAR ARTU « {event} » : {message}",
    },
}


def language_or_default(lang: str | None) -> str:
    return lang if lang in LANGUAGES else DEFAULT_LANGUAGE


def render(template: str, lang: str | None, payload: dict[str, str]) -> str:
    texts = TEMPLATES[template]
    text = texts.get(language_or_default(lang)) or texts[DEFAULT_LANGUAGE]
    return text.format(**{k: v for k, v in payload.items() if k != "lang"})
