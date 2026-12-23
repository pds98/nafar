"""E-mail texts in every app language, same rules as `sms_templates.py` (Wolof is a draft to review)."""

from app.sms_templates import DEFAULT_LANGUAGE, language_or_default

# template -> language -> (subject, text)
TEMPLATES: dict[str, dict[str, tuple[str, str]]] = {
    "password_reset_code": {
        "fr": ("Votre code NAFAR : {code}",
               "Bonjour,\n\nVoici votre code pour choisir un nouveau mot de passe NAFAR : {code}\n\n"
               "Il est valable 15 minutes. Ne le partagez avec personne.\n\n"
               "Vous n'avez rien demandé ? Ignorez ce message, votre mot de passe ne change pas.\n\nL'équipe NAFAR"),
        "en": ("Your NAFAR code: {code}",
               "Hello,\n\nHere is your code to choose a new NAFAR password: {code}\n\n"
               "It is valid for 15 minutes. Do not share it with anyone.\n\n"
               "You did not ask for it? Ignore this message, your password stays the same.\n\nThe NAFAR team"),
        "ar": ("رمز نفر: {code}",
               "السلام عليكم،\n\nهذا رمزك لاختيار كلمة مرور جديدة في نفر: {code}\n\n"
               "صالح لمدة 15 دقيقة. لا تشاركه مع أحد.\n\n"
               "لم تطلب ذلك؟ تجاهل هذه الرسالة، كلمة مرورك لن تتغير.\n\nفريق نفر"),
        "wo": ("Sa kood NAFAR : {code}",
               "Salaam aleekum,\n\nSa kood ngir tànn baatujàll bu bees ci NAFAR mooy : {code}\n\n"
               "Dafay dox 15 simili. Bul ko jox kenn.\n\n"
               "Su dee laajuloo ko, bul ci def dara, sa baatujàll du soppeeku.\n\nEkib NAFAR"),
    },
}


def render(template: str, lang: str | None, payload: dict[str, str]) -> tuple[str, str]:
    texts = TEMPLATES[template]
    subject, text = texts.get(language_or_default(lang)) or texts[DEFAULT_LANGUAGE]
    values = {k: v for k, v in payload.items() if k != "lang"}
    return subject.format(**values), text.format(**values)
