# Architecture NAFAR — v0.1

## 1. Principes

- **Monolithe modulaire** (FastAPI) découpé par domaine : `identity/rbac`, `venues`, `events`
  (applications, allocation, tickets, scans), puis `live`, `talents`, `library`, `academy`…
  Un seul déploiement, une seule base, frontières de modules nettes pour extraire plus tard.
- **PostgreSQL est la source de vérité** pour tout ce qui touche à la capacité et à l'équité.
  Redis sert aux compteurs éphémères, au fan-out temps réel et au rate limiting — jamais aux invariants.
- **La vidéo ne passe jamais par le backend applicatif** : fournisseur de streaming managé + CDN.
- Les services ne `commit` jamais : une requête = une transaction (changement + audit + outbox).

## 2. Modèle de données (Phase 1)

`users`, `role_assignments (role, scope_type, scope_id)`, `venues`, `events`, `event_venues`
(capacité approuvée indépendante par lieu, `held_seats`), `allocation_categories` (quotas),
`applications`, `tickets` (un par place), `scans`, `allocation_runs` / `allocation_results`,
`sensitive_actions` (quatre yeux), `notification_outbox`, `audit_log`, `idempotency_records`,
`assisted_otps`.

Invariant central : `0 <= held_seats <= approved_capacity` (lieu) et `<= quota_seats` (catégorie),
où *held* = offertes en attente de confirmation + confirmées.

## 3. Tirage au sort `nafar-lottery-v1`

1. Inscriptions ouvertes → un organisateur **engage** une graine secrète : seul `sha256(seed)` est
   publié, avec la **source d'entropie publique** qui sera utilisée (ex. résultat d'un tirage public
   à une date donnée).
2. Clôture → `entries_digest` (empreinte des inscriptions) est figé et publié.
3. Tirage par **une autre personne** que celle qui a engagé la graine, avec la valeur d'entropie annoncée.
   `final_seed = sha256(seed:public_entropy)` ; par catégorie (priorité), tri par
   `sha256(final_seed:sha256(application_id))` ; sélection *first-fit* tant que le groupe entier tient.
4. Publication : graine, entropie, résultats (identifiants hachés uniquement). Tout tiers peut recalculer ;
   chaque candidat retrouve sa ligne avec le hash de son identifiant.

Limite connue : la graine est en base jusqu'au tirage. En production, la garder dans un KMS/HSM.

## 4. Temps réel et HYPERLIVE (cible Phases 2–3)

Concepts produit : scène principale internationale, **NAFAR Relay** (le micro passe de ville en ville
dans un même flux), **NAFAR Light** (une lumière silencieuse par spectateur, constellation agrégée),
**NAFAR Surprise** (la régie invite un talent d'un salon vers la scène, avec consentement du récitant
et du tuteur), **NAFAR Highlights** (moments marqués par le public, validés avant publication),
salons régionaux / familiaux et lives d'hôtes vérifiés.

Décisions produit déjà prises : lumières silencieuses pendant la récitation ; « j'aime » uniquement
hors récitation (replays, documentaires, salons) ; aucun classement de récitants.

| Brique | Choix | Raison |
|---|---|---|
| Diffusion principale | Fournisseur managé (ingest RTMP/SRT → HLS/LL-HLS multi-débits) + CDN, mode audio seul | Échelle de centaines de milliers sans charger l'API ; bas débit Afrique de l'Ouest |
| Salons vidéo (familles, centres, régie) | SFU WebRTC managé (type LiveKit Cloud) ; sortie RTMP de la régie vers l'ingest principal | Des centaines de salons ; Surprise = basculer un participant de salon vers la régie |
| Présence / Lights / compteurs | Passerelle WebSocket dédiée (process séparé, même code), Redis : `SADD`/HyperLogLog par événement-minute, fan-out agrégé **toutes les 1 s** | Un message par seconde par client, jamais un par lumière |
| Persistance | Agrégats par minute en PostgreSQL (`light_counts`), pas d'événement individuel conservé | Vie privée, coût |
| Synchronisation versets | Marqueurs horodatés publiés par l'équipe média (`stream:manage`) dans le flux de métadonnées | Pas de texte coranique généré ; texte vérifié uniquement |

Entités prévues (noms alignés avec le dossier produit) :
`LiveSession(event_id, kind=main|room, provider_ref, status)`,
`RelaySegment(session_id, order, city, reciter_id, scheduled_at, started_at)`,
`Room(host_id, type=family|community|regional|hosted, verification_state, recording_policy, capacity)`,
`RoomParticipant(room_id, user_id, role, consent_recorded_at, guardian_consent_id?)`,
`StageInvitation(room_id, participant_id, status, reciter_consent_at, guardian_consent_at, decided_by)`,
`LightCount(event_id, minute, lights)`, `MomentMark(session_id, user_id, at_offset)`,
`Highlight(session_id, start, end, approval_state, approved_by)`.

Règles techniques à faire respecter dans ce code : une lumière par utilisateur et par événement
(clé Redis par user) ; compteurs publics arrondis et agrégés ; Surprise impossible sans double
consentement enregistré pour un mineur ; Highlights jamais publiés sans validation du comité.

## 5. Suite (Phase 2, incrément 1 — validé)

Comptes par OTP téléphone (et vérification du téléphone à l'inscription, qui ferme le cas de
« squat » de numéro détecté en revue), portées de rôles, audit, i18n FR/WO, CI. Puis : quotas
redistribuables, observateur du comité pour le tirage, approbation à deux pour les rôles privilégiés,
rate limiting Redis sur login/OTP, notifications réelles via un agrégateur SMS sénégalais.
