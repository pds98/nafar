# NAFAR — application mobile (Flutter)

Application des fidèles : consulter les événements, demander une place sur site
(tirage au sort équitable) ou participer à distance, confirmer/libérer une place,
présenter son billet QR (disponible hors ligne), suivre le direct (simulé).

Gratuit, sans publicité, sans classement ni mesure de popularité. Aucun texte
coranique n'est généré ni codé en dur : les zones de récitation sont des
emplacements réservés à un contenu fourni par une source validée.

> ℹ️ `flutter analyze --no-fatal-infos` (0 erreur, 0 avertissement ; infos de
> dépréciation seulement) et `flutter test` passent avec Flutter 3.50.3 stable.
> L'application n'a pas encore été lancée sur un appareil réel.

## Prérequis

- Flutter 3.24+ (Dart 3.5+)
- Backend NAFAR (`../backend`) lancé, par défaut sur le port 8000

## Premier lancement

Les projets `android/` et `ios/` sont versionnés : ne pas relancer `flutter create`.

```bash
cd mobile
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

Version web (même code, servie en production par `Dockerfile.web`, voir `../deploy/README.md`) :

```bash
flutter build web --release --no-web-resources-cdn --dart-define=API_BASE_URL=https://api.<domaine>
```

### Fichier Android à installer (APK)

```bash
flutter build apk --release --target-platform android-arm,android-arm64 \
  --dart-define=API_BASE_URL=https://api.<domaine> --dart-define=PUBLIC_APP_URL=https://app.<domaine>
# -> build/app/outputs/flutter-apk/app-release.apk
```

La signature vient de `android/key.properties` (jamais versionné, comme les `.jks`) :
`storeFile`, `storePassword`, `keyAlias`, `keyPassword`. Sans ce fichier, l'APK est signé avec la clé de
débogage de la machine. Une mise à jour ne s'installe par-dessus l'ancienne que si la clé est la même et si
le numéro après `+` dans `version:` (`pubspec.yaml`) augmente. Ajouter `TICKET_KEY_ID` pour le contrôle d'entrée.

### iPhone (TestFlight)

Il faut un Mac avec Xcode et un compte Apple Developer payant. Ouvrir `ios/Runner.xcworkspace`, cible Runner,
« Signing & Capabilities » : choisir l'équipe. Puis `flutter build ipa` avec les mêmes `--dart-define`, et
envoyer `build/ios/ipa/*.ipa` avec Transporter. À l'envoi, Apple pose une question sur le chiffrement : l'app
embarque WebRTC (chiffrement standard, hors iOS), la réponse n'est donc pas « aucun ».

### Notes plateforme

- Identifiant sur les deux systèmes : `sn.nafar.app` (définitif une fois sur un magasin).
- Icône et écran de démarrage : `python tool/make_icons.py` redessine toutes les tailles.
- Textes des autorisations iPhone : `ios/Runner/{fr,en,ar}.lproj/InfoPlist.strings` (le wolof n'est pas une
  langue système d'iOS : le français s'affiche). Données déclarées à Apple : `ios/Runner/PrivacyInfo.xcprivacy`.
- HTTP en clair : autorisé seulement dans la version de débogage Android.
- Qibla : la boussole d'Android et des navigateurs montre le nord magnétique ; `declination.dart` corrige
  (modèle WMM2025, valable jusqu'à fin 2029).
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
    auth/                          # connexion par SMS (principal) ; e-mail + mot de passe (« Autres options »)
    events/                        # liste, détail + compte à rebours, demande (sur site / à distance)
    my_applications/               # statuts, échéance de confirmation, confirmer / libérer
    tickets/                       # billets QR (qr_flutter), cache hors ligne
    live/                          # direct SIMULÉ, mode audio seul, sans commentaires ni réactions
    settings/                      # langue, déconnexion
    home/                          # barre de navigation 5 onglets (StatefulShellRoute)
    discover/, quran/              # onglets du prototype — espaces réservés (« Bientôt »)
    my_space/                      # Mon espace : demandes, billets, réglages
    scan/data/                     # client des scans (staff) : /event-venues/{id}/scans, /scans/batch
  l10n/app_{fr,en,ar,wo}.arb       # fr = modèle ; wo complet mais rédigé par machine (relecture native obligatoire)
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
- **Wolof** : voir la section « Wolof » ci-dessous. Les widgets
  Material/Cupertino utilisent la localisation française.
- **Connexion par téléphone (principale)** : écran 1 = numéro (indicatif
  `+221` par défaut, modifiable ; normalisé en E.164 par
  `features/auth/domain/phone.dart`), écran 2 = code à 6 chiffres avec
  renvoi possible après 60 s. En mode SMS simulé, le code renvoyé par le
  backend (`simulated_code`, dev uniquement) est affiché avec le badge
  « Simulé ». Si le numéro n'a pas de compte (`full_name_required`), l'écran
  demande le nom et la langue puis renvoie le MÊME code (non consommé par le
  backend). Les 429 (`rate_limited`, `otp_rate_limited`) affichent un message
  d'attente. L'e-mail + mot de passe reste accessible via « Autres options »
  (`/login/password`).
- **Session révoquée** : toute réponse 401 `invalid_token` (jeton expiré ou
  révoqué côté serveur), et toute autre 401 hors `/auth/*`, efface le jeton
  stocké ; la redirection du routeur renvoie vers la connexion
  (`ApiException.shouldSignOut`).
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

## Wolof

`lib/l10n/app_wo.arb` couvre **toutes** les clés du modèle français, mais ce
texte a été **rédigé par machine** (wolof urbain courant du Sénégal, alphabet
latin, orthographe CLAD quand elle était sûre, emprunts français usuels
conservés : « tike », « palaas », « direct », « pub »…). **Il doit être relu et
corrigé par un locuteur natif avant toute mise en production.** La note
`@@x-review` en tête du fichier le rappelle.

Points à vérifier en priorité : abréviations du compte à rebours
(`countdownDays` « b », `countdownHours` « w »), « tiraas » (tirage au sort),
« baatujàll » (mot de passe), « Réglage yi », le badge « Simulé » laissé en
français, et le ton des messages d'erreur. Termes religieux : « Alxuraan »
pour le Coran ; aucun verset ni texte coranique n'est écrit dans les
traductions.

## Fonctionnalités simulées

- Diffusion en direct : écran clairement marqué « SIMULATION — streaming non
  connecté » + badge « Simulé ». Aucun flux réel.
- SMS : codes de connexion envoyés par un SMS **simulé** côté backend ; en
  dev, le code est affiché dans l'app avec le badge « Simulé ».
- Paiements : non présents dans l'application mobile.
