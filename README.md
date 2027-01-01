# NAFAR — Une voix. Des millions de cœurs.

Plateforme numérique pour la récitation coranique, la découverte de talents et les événements
religieux hybrides (Sénégal, Afrique de l'Ouest, diaspora). *Nom de travail, sous réserve de
validation par les ayants droit.*

> Toutes les données de démonstration sont **fictives**. Les SMS, le streaming vidéo et les
> paiements sont **simulés** (`NAFAR_SMS_SIMULATED`, `NAFAR_STREAMING_SIMULATED`,
> `NAFAR_PAYMENTS_SIMULATED`) et signalés « Simulé » dans les interfaces.

## Monorepo

| Dossier | Contenu | État |
|---|---|---|
| `backend/` | API FastAPI (monolithe modulaire), PostgreSQL/PostGIS, Redis, Alembic | Tests : `pytest` (base `nafar_test`), dont la concurrence |
| `admin/` | Console d'administration Next.js 15 (organisateurs, lieux, tirage, occupation) | `tsc` + `next build` OK |
| `mobile/` | Application Flutter (Riverpod, GoRouter), FR/EN/AR/WO, RTL | `flutter analyze` et `flutter test`, aussi en CI |
| `docs/` | Architecture, décisions, plan temps réel HYPERLIVE | |

## Démarrage local

```bash
docker compose up --build            # db (PostGIS) + redis + api :8000 + worker + admin :3001
docker compose exec api python seed.py   # données de démo fictives
# API docs : http://localhost:8000/docs   — Admin : http://localhost:3001
```

Comptes de démo : `organisatrice@demo.nafar.test`, `organisateur2@demo.nafar.test`,
`lieu@demo.nafar.test`, `coord@demo.nafar.test`, `admin@demo.nafar.test`,
`auditeur@demo.nafar.test` — mot de passe `demo-nafar-2027`.

Sans Docker (backend) :

```bash
cd backend && python -m venv .venv && .venv/bin/pip install -e ".[dev]"
createdb nafar_test && NAFAR_DATABASE_URL=postgresql+psycopg://…/nafar_test .venv/bin/pytest
```

## Ce qui est garanti par le code (module événements)

- **La capacité approuvée n'est jamais dépassée** : UPDATE conditionnels atomiques + contraintes
  `CHECK` en base, par lieu et par quota de catégorie (tests de concurrence à 40 threads).
- **Candidature ≠ place offerte ≠ réservation ≠ présence réelle ≠ estimation** : statuts
  distincts, compteurs distincts sur le tableau d'occupation.
- **Tirage au sort équitable et vérifiable** (commit-reveal, quatre yeux, entropie publique annoncée,
  empreinte des inscriptions figée à la clôture) : voir `docs/ARCHITECTURE.md`.
- **Idempotence** (`Idempotency-Key`) sur candidature et confirmation ; scans idempotents par UUID
  d'appareil, synchronisation hors ligne par lot.
- Liste d'attente en ordre de tirage, échéance de confirmation (jamais après le début de
  l'événement), libération automatique par le service `worker` (`python -m app.worker`, toutes les
  30 s ; `--once` pour un cron), qui envoie aussi les SMS (simulés).
- **Rejeu indépendant du tirage** : `python3 backend/tools/verify_lottery.py <url ou fichier JSON
  de /allocation-runs/{id}>` (Python standard seul, aucun code NAFAR) refait tout le tirage.
- Billets uniques par place (QR signé Ed25519, vérifiable hors ligne), code SMS de secours à 10
  caractères, billet imprimable (PDF), anti-passback, comptage entrées/sorties, conflits hors ligne
  signalés au superviseur.
- **Direct** en audio seul (48/96/160 kb/s, lisible en 3G), jetons de lecture, audience estimée
  sans identifier personne, **NAFAR Light** (une lumière silencieuse par personne), **Relay** pilote
  validé par le comité, mode récitation ; régie et tableau de l'organisateur (actualisé toutes les
  5 s) ; checklist de préparation des centres avant validation. Streaming simulé : son de test.
- **Nafar Talents** : candidature d'un adulte ou d'un enfant par son parent (accord versionné et
  révocable), envoi de l'enregistrement par morceaux qui reprend après une coupure (tus), copie
  anonymisée (audio seul, sans métadonnées), anti-doublon, grille du comité, jury anonyme avec
  conflits d'intérêts et récusation, décision humaine tracée, retours écrits après publication.
- **Prêt pour le pilote** : vrais fournisseurs branchables par configuration (SMS Twilio pour tous
  les pays et Orange Sénégal en option, anti-robot Turnstile avant chaque SMS) ; vidéo et directs
  **auto-hébergés et gratuits** (MediaMTX, FFmpeg, Caddy, disque du serveur, bascule S3 possible) ;
  déploiement de test en un serveur : voir
  [deploy/README.md](deploy/README.md).
- Annulation / report avec **validation par une seconde personne** ; alertes d'urgence ;
  journal d'audit **append-only** (triggers UPDATE/DELETE/TRUNCATE).
- Inscription assistée par le personnel avec **code OTP** envoyé au téléphone de la personne.

L'autorité sur les opérations physiques reste celle du personnel qualifié des lieux et de la
sécurité publique : la plateforme outille, elle ne décide pas.
