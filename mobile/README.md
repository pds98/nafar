# NAFAR — application mobile (Flutter)

Application des fidèles : consulter les événements, demander une place sur site
(tirage au sort équitable) ou participer à distance, confirmer/libérer une place,
présenter son billet QR (disponible hors ligne), suivre le direct (simulé).

Gratuit, sans publicité, sans classement ni mesure de popularité. Aucun texte
coranique n'est généré ni codé en dur : les zones de récitation sont des
emplacements réservés à un contenu fourni par une source validée.

> ⚠️ Ce code a été écrit sans SDK Flutter disponible : il n'a **pas encore été
> compilé ni testé**. Les modèles et le client HTTP purs Dart ont été analysés
> (`dart analyze`), et tous les fichiers passent `dart format` (syntaxe valide).
> Lancez `flutter analyze` et `flutter test` en premier.

## Prérequis

- Flutter 3.24+ (Dart 3.5+)
- Backend NAFAR (`../backend`) lancé, par défaut sur le port 8000

## Premier lancement

Les dossiers plateformes (`android/`, `ios/`) ne sont pas versionnés ici ;
générez-les une fois :

```bash
cd mobile
flutter create . --org sn.nafar --project-name nafar --platforms android,ios
flutter pub get
flutter gen-l10n            # génère lib/l10n/app_localizations*.dart
```

Puis :

```bash
# Émulateur Android (10.0.2.2 = machine hôte)
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000

# Simulateur iOS / appareil sur le même réseau
flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8000

flutter analyze
flutter test
```

Notes plateforme :
- Android en HTTP clair (dev) : ajouter `android:usesCleartextTraffic="true"`
  dans `android/app/src/debug/AndroidManifest.xml`. En production : HTTPS uniquement.
- `flutter_secure_storage` requiert `minSdkVersion 18` (Android) et le
  partage de trousseau par défaut sur iOS.
- Si votre version de Flutter refuse l'option `synthetic-package` de
  `l10n.yaml`, supprimez simplement la ligne (le comportement voulu — fichiers
  générés dans `lib/l10n/` — est le défaut des versions récentes).

## Architecture

```
lib/
  main.dart, app.dart              # ProviderScope, MaterialApp.router, Directionality
  core/
    config/app_config.dart         # API_BASE_URL via --dart-define
    api/api_client.dart            # Dio + AuthInterceptor (Bearer, 401 → déconnexion)
    api/idempotency.dart           # Idempotency-Key (uuid v4) — une clé par intention utilisateur
    api/api_exception.dart         # erreurs normalisées (réseau / HTTP / detail FastAPI)
    auth/token_storage.dart        # flutter_secure_storage (jeton + cache billets + langue)
    theme/tokens.dart              # tokens PUBLIÉS v0.1 (nafar/design/tokens.json) — miroir de admin/src/app/tokens.css
    theme/app_theme.dart           # ThemeData M3 : palettes light / dark / live
    router/app_router.dart         # GoRouter + redirection d'authentification
    router/routes.dart             # chemins (onglets Accueil, Découvrir, Live, Coran, Mon espace)
    l10n/                          # locale (fr par défaut), RTL, repli Wolof → fr pour les widgets Material
    models/                        # miroir de backend/openapi.json : Event, Application, Ticket, Me, Scan
    widgets/                       # SimulatedBadge, StatusPill, ErrorView
  features/
    auth/                          # connexion / inscription (téléphone ou e-mail)
    events/                        # liste, détail + compte à rebours, demande (sur site / à distance)
    my_applications/               # statuts, échéance de confirmation, confirmer / libérer
    tickets/                       # billets QR (qr_flutter), cache hors ligne
    live/                          # direct SIMULÉ, mode audio seul, sans commentaires ni réactions
    settings/                      # langue, déconnexion
    home/                          # barre de navigation 5 onglets (StatefulShellRoute)
    discover/, quran/              # onglets du prototype — espaces réservés (« Bientôt »)
    my_space/                      # Mon espace : demandes, billets, réglages
    scan/data/                     # client des scans (staff) : /event-venues/{id}/scans, /scans/batch
  l10n/app_{fr,en,ar,wo}.arb       # fr = modèle ; wo PARTIEL (TODO relecture locuteur natif)
test/                              # tests widget + unitaires
```

### Choix notables

- **Idempotence** : la clé est générée à l'ouverture de la feuille de demande
  (régénérée si le contenu change) et à la création de la carte « confirmer » ;
  elle est réutilisée pour toute nouvelle tentative de la même action.
- **Hors ligne** : l'état connecté ne dépend que de la présence du jeton, pas
  d'un appel `/me`, afin que les billets en cache restent accessibles sans
  réseau. Le cache des billets (charges QR) est stocké dans le stockage sécurisé
  et effacé à la déconnexion.
- **RTL** : `Directionality` est imposée depuis la locale (arabe → RTL) ; les
  marges utilisent `EdgeInsetsDirectional` là où c'est pertinent. Les numéros
  de téléphone/e-mails restent saisis en LTR.
- **Polices arabes** : `fontFamilyFallback` liste Noto Naskh Arabic, Amiri…
  Pour un rendu homogène, embarquez « Noto Naskh Arabic » (OFL) dans `pubspec.yaml`.
- **Wolof** : traduction partielle (TODO), clés manquantes → français. Les
  widgets Material/Cupertino utilisent la localisation française.
- **Tokens** : `tokens.dart` reprend les tokens publiés v0.1
  (`nafar/design/tokens.json`) : émeraude / or / ivoire / marine, palettes
  light, dark et live, Cormorant (titres ≥ 22 px), Manrope (UI), Amiri Quran /
  Amiri (texte coranique), cibles tactiles 44 px (bouton principal 48 px),
  mouvements 350 ms / 300 ms coupés en mouvement réduit et pendant une
  récitation (`NafarMotion.of`). Les polices doivent être embarquées
  (`pubspec.yaml`, section `fonts:` commentée) ; à défaut, repli système.
  L'app est en thème clair (`ThemeMode.light`) tant que les écrans utilisent
  les constantes `NafarColors` (palette claire) ; l'écran Live utilise la palette `live`.
- **Contrat d'API** : erreurs `{"detail": {"code", "message"}}` → `ApiException.code`,
  traduit dans `errorMessage()` ; 422 FastAPI → `validation_error`. Demande à
  distance : uniquement `{"mode": "remote"}` ; sur place : `category_code`
  omis (défaut serveur `general`). Seuls les lieux dont la capacité est
  approuvée (`capacity_status = approved`) sont proposés.
- **Règles produit** : la « lumière » du Live est silencieuse (ni animation,
  ni compteur, ni notification) ; aucun « J'aime » pendant une récitation
  (uniquement replays / documentaires / salons hors récitation, à venir) ;
  aucun classement de récitateurs.

## Fonctionnalités simulées

- Diffusion en direct : écran clairement marqué « SIMULATION — streaming non
  connecté » + badge « Simulé ». Aucun flux réel.
- SMS / paiements : non présents dans l'application mobile.
