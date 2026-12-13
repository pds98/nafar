# NAFAR — Console d'administration (Next.js 15)

Console web pour organisateurs, responsables de lieux et auditeurs : événements,
lieux et capacités approuvées, ouverture/clôture des inscriptions, tirage au sort
vérifiable (commit → draw → audit), tableau d'occupation en temps quasi réel.

Interface en français par défaut. Aucune publicité, aucun classement, aucune
mesure de popularité. Aucun texte coranique n'est généré ou affiché.

## Prérequis

- Node.js 22+
- Backend NAFAR (FastAPI, `../backend`) lancé, par défaut sur `http://localhost:8000`

## Démarrage

```bash
cp .env.example .env.local        # puis ajuster NEXT_PUBLIC_API_BASE_URL
npm install
npm run dev                       # http://localhost:3001
```

Vérifications :

```bash
npm run typecheck                 # tsc --noEmit
npm run build                     # build de production
```

Le backend doit autoriser l'origine `http://localhost:3001` en CORS.

## Structure

```
src/
  app/
    tokens.css                    # tokens publiés v0.1 (miroir : mobile/lib/core/theme/tokens.dart)
    globals.css                   # styles globaux (sans UI kit)
    layout.tsx                    # AuthProvider + AppShell (garde d'authentification)
    login/                        # connexion : mot de passe, ou code SMS (OTP, simulé en dev)
    events/                       # liste ; new/ création ; [id]/ détail
    event-venues/[id]/occupancy/  # tableau d'occupation (polling 10 s)
    allocation-runs/[runId]/      # audit du tirage (empreinte, graine, résultats)
    venues/                       # file de validation + proposition de lieu
    assisted/                     # inscription assistée (staff, OTP)
    operations/                   # tâches de maintenance (expirations, notifications)
  components/                     # AppShell, ConfirmModal, SimBadge, StatusBadge, ErrorAlert
  lib/
    api.ts                        # client API typé — UN SEUL fichier à ajuster si le contrat change
    auth.tsx                      # contexte d'authentification
    format.ts                     # formats fr-FR, libellés de statut
    phone.ts                      # normalisation E.164 (indicatif +221 par défaut), comme le mobile
```

## Authentification — note de sécurité

Pour le MVP, le jeton JWT (bearer) est stocké dans `localStorage`
(`nafar_admin_token`). **Ce n'est pas la cible de production** : la cible est un
cookie `httpOnly; Secure; SameSite=Strict` posé par le backend (avec protection
CSRF), afin que le jeton ne soit jamais accessible au JavaScript (XSS). Le
passage se fera dans `src/lib/api.ts` (`credentials: "include"`, suppression de
`getToken/setToken`).

Une réponse 401 efface le jeton et renvoie vers `/login`.

## Fonctionnalités simulées

Les intégrations suivantes ne sont pas connectées et sont signalées par un badge
**« Simulé »** dans l'interface : SMS, diffusion en direct (streaming), paiements.

## Contrat d'API

`src/lib/api.ts` reflète exactement `backend/openapi.json` (schémas et chemins).

- Erreurs : `{"detail": {"code", "message"}}` (le `code` est traduit en français
  dans `api.ts`) ; erreurs de validation FastAPI 422 : `{"detail": [{loc, msg}]}`.
- Report / annulation : `202` + `SensitiveAction` en attente ; un **second
  organisateur** approuve ou rejette dans le panneau « Actions sensibles » de la
  page événement (le demandeur peut retirer sa demande, pas l'approuver).
- Capacité d'un lieu : proposée par l'organisateur, approuvée par le
  gestionnaire du lieu (`POST /event-venues/{id}/approve-capacity`).
- Tirage : la graine est engagée **pendant** les inscriptions (requis pour
  clôturer) ; le tirage a lieu après clôture, avec une entropie publique
  optionnelle. La page d'audit vérifie localement `sha256(graine) = seed_hash`
  et recalcule `results_digest` à partir des résultats publiés.
- Lieux : `GET /venues` (défaut `approved`) et `GET /venues?status=pending` pour la file.
- Inscription assistée (`/assisted`) : `POST /assisted/otp` puis
  `POST /events/{id}/assisted-applications` (le code simulé est affiché avec un badge « Simulé »).
- Opérations (`/operations`) : `/admin/jobs/release-expired`, `/admin/jobs/dispatch-notifications`.

## Design

`src/app/tokens.css` reprend à l'identique les tokens publiés
(`nafar/design/tokens.css`, v0.1) puis complète avec les valeurs de
`tokens.json` absentes du CSS généré (palette live, statuts, typo, mouvement).
Polices : Cormorant (titres ≥ 22 px), Manrope (UI), Amiri (arabe / Coran),
chargées depuis Google Fonts — à auto-héberger en production.
