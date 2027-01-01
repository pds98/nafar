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

## 3. Tirage au sort `nafar-lottery-v2`

1. Inscriptions ouvertes → un organisateur **engage** une graine secrète : seul `sha256(seed)` est
   publié, avec la **source d'entropie publique** qui sera utilisée (ex. résultat d'un tirage public
   à une date donnée).
2. Clôture → `entries_digest` (empreinte des inscriptions : identifiant haché, catégorie, taille du
   groupe ; la v1 ne couvrait pas la catégorie) est figé et publié. Plus aucun retrait ni changement
   de catégorie jusqu'au tirage. La graine doit être engagée avant l'heure de clôture annoncée.
3. Tirage par **une autre personne** que celle qui a engagé la graine, avec la valeur d'entropie annoncée.
   `final_seed = sha256(seed:public_entropy)` ; par catégorie (priorité, ordre publié dans
   `draw_category_order`), tri par
   `sha256(final_seed:sha256(application_id))` ; sélection *first-fit* tant que le groupe entier tient.
   Pas de tirage une fois la séance commencée.
4. Publication : graine, entropie, résultats (identifiants hachés uniquement), places libres par
   catégorie (`draw_quotas`) et pour le lieu (`draw_capacity`) au moment du tirage, et
   `results_digest = sha256` des lignes `rang:hash:catégorie:taille:résultat`. Tout tiers peut
   recalculer avec `backend/tools/verify_lottery.py` (Python standard seul) ; chaque candidat
   retrouve sa ligne avec le hash de son identifiant.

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

## 6. Phase 2, incrément 2 — événements et capacité

- **Séances** (`event_sessions`) : un événement peut se tenir à plusieurs dates. Chaque lieu est
  rattaché à une séance (`event_venues.session_id`), avec sa propre capacité approuvée, son tirage et
  ses billets ; un billet du vendredi n'ouvre donc pas l'entrée du samedi. `session_id` vide = horaire
  de l'événement. Une personne fait une seule demande par événement (équité du tirage). Un report
  décale toutes les séances du même écart.
- **Quotas redistribuables** : `POST /event-venues/{id}/quota-transfer` déplace des places *non
  tenues* d'une catégorie à une autre (organisateur dans sa portée, motif obligatoire, audité). La
  capacité du lieu ne change pas ; la liste d'attente de la catégorie qui reçoit est servie aussitôt,
  dans l'ordre du tirage. Entre l'engagement de la graine et le tirage, les quotas sont gelés ; le
  tirage enregistre les quotas qu'il a utilisés (`draw_quotas`), pour que le rejeu reste possible
  après une redistribution.
- **Centres proches** : `POST /venues/nearby` (position dans le corps de la requête, jamais dans
  l'URL ni les journaux, arrondie à ~1 km par l'appli, non stockée). PostGIS `ST_DWithin` sur
  `venues.geog` quand l'extension est là, sinon formule de haversine. L'appli propose de choisir une
  ville : aucune permission de localisation n'est demandée.
- **Test de charge** : `backend/loadtest/capacity_storm.py` (appelle directement la prise de places,
  seul endroit où la capacité peut être dépassée). 10 000 demandes simultanées de 1 à 6
  places sur 3 000 places, 64 connexions, 10 % de désistements pendant la tempête : 3 000 places
  tenues exactement, compteurs lieu et catégorie identiques, aucune place en trop (≈ 18 s, ≈ 550
  demandes/s sur 4 cœurs). Une version réduite tourne dans la CI (`test_capacity_storm_small`).

## 7. Phase 2, incrément 3 — candidatures, tirage, liste d'attente

- **Rejeu par un observateur externe** : `backend/tools/verify_lottery.py` lit uniquement la page
  publique `GET /allocation-runs/{id}` (URL ou fichier JSON) et vérifie la graine contre
  `seed_hash`, l'usage de l'entropie annoncée, les inscriptions contre `entries_digest`, l'ordre
  des catégories et l'ordre dans chaque catégorie, chaque
  résultat (*first-fit* contre `draw_quotas` et `draw_capacity`) et `results_digest`. Code de
  sortie 0 si tout concorde, 1 sinon. Un test le lance dans un interpréteur isolé et vérifie qu'il
  détecte une graine, une entropie, un résultat, une inscription, une catégorie, un ordre ou des
  quotas falsifiés.
- **Fenêtre de candidature** : l'heure de clôture est figée dès l'ouverture ; après elle, les demandes sont refusées
  (`registration_window_closed`). Une demande en cours bloque la clôture jusqu'à son enregistrement
  (verrou partagé sur l'événement), donc l'empreinte figée à la clôture est définitive.
- **Familles** : un groupe est sélectionné entier ou pas du tout ; un groupe trop grand garde son
  rang et un groupe plus petit derrière lui peut prendre les places (tirage et liste d'attente).
- **Accessibilité** : catégorie à quota propre, déclarative ; le besoin (`accessibility_needs`) est
  transmis au lieu. Vérification à l'entrée par le personnel, pas de justificatif en ligne.
- **Échéance de confirmation** : fenêtre de l'événement (1 h à 14 j), jamais après le début de la
  séance du lieu (un report rend la fenêtre normale aux offres en cours) ; plus aucune promotion
  de la liste d'attente une fois cette séance commencée. Les promotions d'une catégorie passent une
  à une, strictement dans l'ordre du tirage.
- **Retrait** : possible tant que les inscriptions sont ouvertes, puis de nouveau après le tirage
  (la place libérée va à la liste d'attente) ; refusé entre la clôture et le tirage.
- **Libération automatique** : le service `worker` libère les offres expirées, sert la liste
  d'attente et envoie les SMS toutes les 30 s (verrous SKIP LOCKED : plusieurs workers possibles).

## 8. Phase 2, incrément 4 — billets, SMS, scan hors ligne

Critère de sortie : **2 000 personnes entrent par 4 appareils hors ligne ; chaque entrée est
synchronisée une seule fois, chaque double admission est signalée, aucun faux billet n'entre**
(`backend/tests/test_tickets_offline.py::test_entry_of_2000_people_on_4_offline_gates`).

- **Billets v2** : QR `NAFAR2.<billet>.<lieu>.<signature>` (identifiants et signature en base64url),
  signature **Ed25519** sur `NAFAR2:<billet uuid>:<lieu uuid>`. Un appareil d'agent vérifie avec la
  seule clé publique (`GET /tickets/signing-key`) : aucun secret sur le téléphone. Les billets
  `NAFAR1` (HMAC) restent acceptés en ligne. Clé privée : `NAFAR_TICKET_SIGNING_KEY` (graine de 32
  octets en base64), obligatoire hors dev.
- **Code SMS de secours** (10 caractères, base32 Crockford, 50 bits, affiché `XXXXX-XXXXX`) : dérivé de
  l'identifiant de la demande avec le secret des billets, envoyé dans le SMS de confirmation, valable
  pour tout le groupe (un passage par personne). La base ne garde qu'une empreinte HMAC pour la
  recherche, et la liste des agents une empreinte PBKDF2 salée (20 000 itérations) : un téléphone
  perdu ne révèle pas les codes (retrouver tous les codes d'un lieu de 2 000 groupes demanderait
  environ deux semaines de calcul GPU haut de gamme ; la liste n'est donnée qu'aux agents du lieu). La saisie tolère minuscules, espaces, tirets, O/0 et I/L/1 (ASCII
  seulement). Une collision de code à la confirmation est tracée et la demande garde son QR seul.
- **Liste signée des agents** (`GET /event-venues/{id}/offline-manifest`) : `payload` JSON signé tel
  quel (billets valides, annulés, empreintes des codes), vérifié par l'appli avant usage ; une liste
  modifiée ou signée par une autre clé est refusée, et l'appli refuse un changement de clé silencieux.
- **Ordre des passages** : chaque billet garde l'heure (appareil) du passage qui a fixé son état ;
  un passage hors ligne synchronisé plus tard et plus ancien ne l'écrase jamais (entrée à la porte A
  puis sortie à la porte B, même si B se synchronise d'abord). Une heure d'appareil en avance est
  ramenée à l'heure du serveur. Une porte hors ligne laisse toujours sortir : la personne a pu
  entrer ailleurs, et une sortie n'est jamais signalée.
- **Hors ligne** : chaque appareil décide seul (il ne connaît que ses propres entrées), garde ses
  passages même après redémarrage et les envoie dès que le réseau revient (`POST /scans/batch`,
  idempotent par `scan_id`, avec `local_result`). Le serveur respecte la décision de la porte : un
  passage refusé sur place est enregistré tel quel sans changer l'état (personne n'est entré). Un
  passage accepté à la porte mais refusé par le serveur (même billet à deux portes, billet annulé
  après le téléchargement de la liste) est **signalé** : liste dans l'admin (page d'occupation,
  « Passages à vérifier ») et `GET /event-venues/{id}/scan-conflicts`. La clôture
  (`POST /scans/{id}/review`, note obligatoire, tracée) demande la permission `scan:review`
  (coordination régionale, organisateur, responsable du lieu) : un agent de porte voit les cas mais
  ne les clôt pas. L'appli envoie ses passages toutes les 30 s, l'un après l'autre si le serveur
  refuse un lot, et ne met de côté qu'un passage illisible (400/422) ; une session expirée ou un
  accès retiré laisse tout en file. Les données de porte sur le téléphone sont rangées par compte
  d'agent. L'appli épingle la clé publique elle-même (pas seulement son identifiant) et recalcule
  l'identifiant ; une version publiée sans `TICKET_KEY_ID` refuse d'ouvrir une porte.
- **Limites** : `NAFAR_TICKET_SECRET` ne doit pas changer pendant un événement (il dérive les codes
  SMS et les anciens billets `NAFAR1`) ; une rotation demandera un numéro de version de clé. Les
  réservations confirmées avant la migration 0008 n'ont pas de code SMS (aucune donnée réelle à ce
  jour : le pilote n'a pas commencé). Les billets `NAFAR1` ne sont vérifiés qu'en ligne : l'appli
  montre un `NAFAR2` à chaque détenteur.
- **Billet imprimable** : `GET /applications/{id}/tickets.pdf` (une page A4 par place, QR + code de
  secours, en français, anglais ou wolof ; l'arabe suivra avec une police intégrée).
- **Appli** : code de secours sous le QR du billet ; « Mon espace › Contrôle des entrées » pour les
  agents (saisie du code ou du contenu du QR, entrée/sortie, file de synchronisation, cas signalés).
  Le scan par caméra viendra avec l'appli des agents (dossiers natifs à créer).


## 9. Phase 2, incrément 5 — live, centres, premier Hyperlive

Critère de sortie : un direct de test lu en 3G en audio seul ; tableau de l'organisateur à jour en
moins de 10 s.

- **Scène principale** (`live_sessions`) : programmée, lancée et terminée par l'équipe média de
  l'événement (`stream:manage`, portée événement). `recitation_active`, basculé par la régie, fait
  reculer l'interface des applis : plus de compteurs ni de programme, seulement le lecteur, la ville
  au micro et la lumière silencieuse.
- **Lecture** : `POST /live-sessions/{id}/playback`, sans compte (accès gratuit, limité à 30 jetons
  par minute et par adresse). Jeton signé HMAC, valable 3 h, lié à la séance et à un identifiant
  d'auditeur aléatoire (jamais l'identifiant du compte). L'appli le renouvelle 5 min avant son
  expiration avec le précédent pour rester le même auditeur ; le serveur accepte un renouvellement
  jusqu'à 10 min après l'expiration (téléphone en veille) et jamais plus de 12 h après le premier
  jeton (ensuite, nouveau jeton, donc nouveau compte dans la limite par adresse ; les renouvellements
  ont leur propre limite, plus large, à cause des NAT d'opérateurs). Les séances d'un événement en
  brouillon ou annulé ne sont pas publiques ; on ne lance pas le direct d'un tel événement. Rendus audio seul 48, 96 et 160 kb/s, le plus bas en premier.
- **Fournisseur simulé** : tant que `NAFAR_STREAMING_SIMULATED` est vrai, l'API joue le rôle du
  fournisseur (`/sim-stream/...`, HLS en direct, fenêtre de 3 segments de 6 s, chacun marqué
  `EXT-X-DISCONTINUITY` puisque c'est le même fichier) avec un **son de test
  à 220 Hz, jamais une voix**. Un segment de 48 kb/s pèse environ 48 Ko (environ 65 kb/s avec le
  conteneur) : il se télécharge en moins de 2 s sur une 3G faible à 200 kb/s. En production, le
  fournisseur géré sert le HLS par son CDN et vérifie le même jeton.
- **Audience estimée** : le lecteur envoie un battement toutes les 30 s avec son jeton ; Redis tient
  un HyperLogLog par séance et par minute (auditeurs distincts sur la dernière minute). Par pays,
  seulement au-delà de 500 auditeurs. Les chiffres publics sont arrondis vers le bas (moins de 10
  affiche 0) et masqués pendant la récitation ; l'organisateur voit l'estimation exacte.
- **NAFAR Light** : `POST /live-sessions/{id}/light`, avec compte, **une lumière par personne et par
  événement** (ensemble Redis par événement). Aucun son, aucune animation ; la constellation de
  l'appli est un ciel fixe dont la densité suit le nombre de lumières. Le worker enregistre chaque
  minute le total dans `light_counts` ; qui a allumé n'est jamais écrit en base.
- **NAFAR Relay (pilote)** : programme de villes (`relay_segments`) ; le comité valide chaque
  récitant (`relay:approve`) ; la régie passe le micro à la ville suivante, refusé si son récitant
  n'est pas validé ; une seule ville à l'antenne (index unique partiel). Le programme public ne
  montre que les récitants validés ; la régie et le comité voient tout, et l'API indique à chacun ce
  qu'il peut faire (`can_manage`, `can_approve_relay`). Une ville prévue peut être retirée du
  programme ; seule une ville prévue d'un direct non terminé peut être validée.
- **Centres de diffusion** : checklist de préparation par lieu (capacité validée, issues de secours,
  premiers secours, écran et son testés avec le flux de test, accessibilité, équipe responsable),
  cochée par le responsable de ce lieu uniquement (verrou sur la ligne du lieu, partagé avec la
  validation, pour qu'un point décoché au même moment ne passe pas). La validation du lieu est refusée tant qu'un point manque ;
  décocher un point d'un lieu validé retire sa validation (nouvelles demandes bloquées).
- **Tableau de l'organisateur** : `GET /events/{id}/dashboard` (agrégats seulement : demandes,
  places confirmées, présents, estimation terrain, audience en ligne, lumières), calculé à chaque
  appel ; l'admin l'interroge toutes les 5 s, donc un passage à la porte y apparaît en moins de
  10 s. Chaque lieu n'apparaît qu'aux personnes autorisées à voir son occupation ; les chiffres de
  tout l'événement (audience en ligne, lumières, inscriptions au direct) sont réservés à ceux qui
  voient l'événement entier (`event_wide`), pas au responsable d'un seul lieu.
- **Limites** : pas encore de passerelle WebSocket (les écrans interrogent l'état toutes les 3 à
  5 s, mis en cache 2 s) ; pas de marqueurs de versets (ils attendent un texte coranique validé par
  le comité) ; salons, Surprise et Highlights viennent en Phase 3.

## 10. Phase 2, incrément 6 — talents et jury

Critère de sortie : un juré note 20 auditions sans jamais recevoir d'identité dans l'API
(`tests/test_talents.py`, qui cherche noms, régions, identifiants et métadonnées du fichier dans tout
ce que le juré reçoit, audio compris).

- **Séparation identité / jugement** : `candidates` (qui) ne sont jamais lus par `app/api/jury.py`.
  Le juré n'atteint que `jury_assignments`, le code anonyme tiré au hasard (`ABC-DEF`, sans 0/O ni
  1/I/L), la grille, la forme d'onde (64 pics) et la copie anonymisée de l'audio. Aucun modèle de
  réponse côté jury n'a de champ pour un nom, une région, un âge ou un compte. Les résultats du comité
  sont aussi par code, triés par code, jamais classés.
- **Candidats et accord parental** : un adulte candidate pour lui-même ; pour un mineur, c'est le
  parent ou tuteur, avec un accord explicite sur un texte versionné (`CONSENT_TEXT_VERSION`). L'accord
  est révocable à tout moment : les auditions non publiées sont retirées, leurs fichiers supprimés et
  les affectations et notes du jury effacées.
- **Envoi reprenable** : protocole tus 1.0.0 (création + cœur) : `POST /talent/submissions/{id}/upload`
  (`Upload-Length`), `HEAD /uploads/{id}` (où en est le serveur), `PATCH /uploads/{id}` (morceau à
  l'`Upload-Offset` attendu, 409 sinon). Morceaux de 8 Mo au plus côté serveur, 256 Ko côté appli ;
  l'appli redemande l'offset après chaque coupure et ne renvoie rien deux fois.
- **Anonymisation** (worker, ffmpeg) : copie AAC mono sans vidéo (ni visage ni pochette), toutes les
  métadonnées retirées, drapeaux bit-exact (même pas la version de l'encodeur), date du fichier
  remise à zéro ; l'original est supprimé. Durée 5 s à 15 min, mesurée sur le son décodé (pas sur
  l'en-tête du fichier) et décodage coupé à 15 min. ffmpeg ne lit que des fichiers locaux, dans des
  formats audio connus (pas de liste de lecture ni d'accès réseau), avec un délai maximum. Le worker
  prend un fichier en bail court, travaille hors transaction, puis réécrit en vérifiant que
  l'audition n'a pas été retirée entre-temps (sinon il efface sa copie) ; les fichiers ne sont
  supprimés qu'après validation de la transaction. Empreinte SHA-256 du son décodé (8 kHz mono) : le même
  enregistrement retagué ou réencapsulé est reconnu comme doublon et mis de côté pour le comité ; un
  nouvel enregistrement de la même personne n'est pas un doublon. Le comité écoute et tranche
  (nouvelle audition ou copie refusée). Un fichier refusé peut être remplacé par une nouvelle
  candidature ; un adulte n'a qu'un profil de candidat, un parent au plus 12 enfants.
- **Jury** : le comité nomme les jurés d'un concours (rôle juré, portée `competition`) ; un membre
  du comité, qui voit les identités, ne peut pas être juré du même concours. Au lancement
  de l'évaluation, chaque audition prête va à N jurés (charge équilibrée, départage aléatoire). Un
  juré ne reçoit jamais l'audition d'un candidat qu'il gère ou dont il est le tuteur, ni celle d'un
  candidat que le comité a rapproché de l'une de ses déclarations de conflit (le juré n'est pas
  informé du rapprochement). Déclarations et rapprochements se font avant l'évaluation, qui ne
  démarre pas tant qu'une déclaration n'est pas examinée ni qu'un envoi complet est en préparation :
  pendant l'évaluation, un rapprochement ferait disparaître un code et le révélerait.
  « Je reconnais cette voix » le récuse : l'audition passe à un autre
  juré. Notes indépendantes, sur chaque critère, définitives une fois envoyées, jamais montrées aux
  autres jurés ; total pondéré sur 100. Les notes ne sont pas écrites dans le journal d'audit.
- **Décision et publication** : le comité qualifie ou non chaque audition, avec un motif, une fois
  toutes les notes reçues (audité). À la publication, le candidat voit la décision, la moyenne et les
  retours écrits, sans savoir quel juré a écrit quoi ; jamais ses notes avant. Retirer l'accord
  parental efface aussi les enregistrements des concours déjà publiés (la décision reste).
- **Riwaya** : chaque concours est en Hafs ou en Warsh, jamais les deux.
- **Limites** : stockage local (`NAFAR_MEDIA_DIR`, volume partagé entre l'API et le worker) en
  attendant un stockage objet chiffré ; l'appli choisit un fichier audio (l'enregistrement direct
  dans l'appli viendra ensuite) ; l'envoi s'arrête si l'on quitte l'écran (il reprend au retour) ;
  l'empreinte ne reconnaît pas une même récitation réenregistrée ; profils publics et appréciation du
  public : Phase 3.

## 11. Pilote régional — fournisseurs réels et déploiement de test

Chaque service extérieur est derrière une petite interface (`backend/app/providers/`) et se branche
par variables d'environnement. L'API refuse de démarrer si un fournisseur activé n'a pas ses clés.

- **SMS** (`providers/sms.py`) : routage par préfixe (`NAFAR_SMS_ROUTES`, le préfixe le plus long gagne,
  `*` en dernier). Twilio pour tous les pays, Orange Sénégal en option pour `+221` (Orange ne livre
  qu'au Sénégal). La boîte d'envoi travaille par lots de 25 : réservation (`sending`, bail de 5 min),
  appel au fournisseur **hors transaction**, résultat écrit aussitôt pour chaque message et seulement
  par la réservation qui l'a envoyé (une ligne reprise par un autre worker n'est pas écrasée).
  Panne, limitation ou identifiants refusés → remis en file après 1 puis 5 min, 3 essais au plus
  (plantages compris) ; un code remplacé par un nouveau n'est jamais envoyé (`cancelled`) ;
  numéro refusé → échec immédiat. Les codes sont effacés dès que la ligne est définitive ;
  `last_error` ne garde que le code d'erreur du fournisseur (jamais son texte, qui cite le numéro).
- **Anti-robot** (`providers/captcha.py`) : Cloudflare Turnstile vérifié avant tout SMS de connexion
  (vérifiée avant les limites par adresse, avec sa propre limite ; échec fermé si Turnstile ne répond pas ; jeton refusé s'il n'a pas été créé par notre page,
  `action=nafar-otp`). Obligatoire hors `dev` dès que les SMS sont réels.
  `GET /config/public` dit aux applis s'il faut le passer ; `GET /captcha` sert la page du widget
  (CSP stricte, interdite d'intégration par un autre site) que l'appli mobile affiche dans une web view et dont le jeton revient par le canal
  JavaScript `NafarCaptcha`.
- **Stockage** (`providers/storage.py`) : disque du serveur (par défaut, servi par l'API avec les
  requêtes Range) ou tout stockage compatible S3 (liens temporaires), interchangeables par
  `NAFAR_STORAGE_BACKEND` ; `tools/migrate_storage.py` copie l'existant. Seule la copie
  anonymisée part dans le bucket ; l'envoi brut reste sur le volume du serveur jusqu'à
  l'anonymisation puis est effacé. En cas de panne du bucket, le travail est retenté (bail de 15 min).
  Les suppressions (retrait, accord révoqué) passent par la file `storage_deletions` : exécutées juste
  après le commit, jamais avant, et retentées par le worker tant que le bucket refuse.
- **Direct** (`providers/stream.py`, `api/media_gate.py`) : **MediaMTX** auto-hébergé, un chemin par
  direct (`rec/<id>` enregistré, `live/<id>` jamais enregistré). OBS envoie en RTMP ou SRT, le
  téléphone en WebRTC (WHIP). Avant chaque envoi, MediaMTX demande à l'API (`/internal/mediamtx/auth`) :
  la clé (HMAC du chemin, jamais stockée) doit correspondre et le direct doit être encore ouvert en base.
  Pour regarder, Caddy demande à l'API (`/internal/live-gate`, `forward_auth`) avant chaque playlist,
  segment ou échange WebRTC : le lien porte un jeton qui expire avec le jeton de lecture NAFAR.
  À la fin du direct, l'API coupe l'émetteur (API de MediaMTX). MediaMTX ne transcode pas ;
  les enregistrements sont convertis une fois par le worker (FFmpeg, une vidéo à la fois, `nice`).
  `NAFAR_STREAMING_SIMULATED=true` (développement) remplace tout par une tonalité de test.
- **Déploiement** (`deploy/`) : Docker Compose sur un serveur, Caddy pour HTTPS, sauvegarde nocturne,
  `tools/grant_role.py` pour le premier administrateur. Guide pas à pas : `deploy/README.md`.

## 12. Nafar Academy — première version

Apprendre le Coran avec un enseignant validé, suivre sa mémorisation, sans classement.
API : `app/api/academy.py` (préfixe `/academy`), tests : `tests/test_academy.py`.

- **Enseignants** (`teacher_profiles`) : toute personne connectée dépose un profil (nom affiché, riwayat
  enseignées, langues, ijaza déclarée). Le comité (`teacher:approve`, comité et admin plateforme) le
  valide après vérification humaine de l'ijaza ; personne ne valide son propre profil. La validation
  donne le rôle `teacher` ; un refus ou une suspension demande une note et retire le rôle, et une
  suspension masque aussitôt les parcours. Changer ses riwayat ou son ijaza renvoie le profil au comité.
- **Parcours** (`courses`, `course_steps`) : une seule riwaya par parcours, parmi celles validées pour
  l'enseignant ; jamais de mélange Hafs/Warsh. Une étape n'est qu'une référence (sourate, premier et
  dernier verset), vérifiée selon la numérotation de la riwaya du parcours : 6236 versets en Hafs
  (compte koufi), 6214 en Warsh (compte médinois). Aucun texte coranique n'est stocké ni généré. Les
  étapes et la riwaya sont figées à la publication ; un parcours archivé ne prend plus d'inscriptions.
- **Métadonnées** (`app/data/quran_surahs.json`) : noms des sourates et nombre de versets par riwaya,
  extraits du paquet npm `quran-meta` 7.1.0 (licence MIT) par `tools/gen_quran_meta.py`, qui lit les
  tableaux de données sans exécuter le JavaScript du paquet et vérifie les totaux. À régénérer, jamais
  à modifier à la main.
- **Élèves et mineurs** (`learners`, `enrollments`) : un adulte s'inscrit lui-même ; un enfant est
  inscrit par son parent ou tuteur, avec un accord sur un texte versionné (`CONSENT_TEXT_VERSION`) à
  chaque inscription. L'enseignant voit un nom et la mention « mineur », jamais un numéro de téléphone
  ni une date de naissance. Places limitées par parcours (ligne du parcours verrouillée pendant
  l'inscription : jamais de dépassement). Un enseignant ne s'inscrit pas à son propre parcours. Le
  parent peut retirer l'inscription ou effacer l'élève avec toute sa progression.
- **Suivi** (`step_progress`) : l'élève (ou son parent) dit « en cours » ou « je la connais » ; seul
  l'enseignant du parcours valide une étape, après écoute, ou la renvoie « à retravailler » avec un mot.
  Les étapes validées reviennent en révision espacée (1, 3, 7, 14, 30 puis 60 jours ; « difficile »
  repart à 1 jour). Pas de score, pas de comparaison : la classe de l'enseignant est triée par nom.
- **Interfaces** : appli mobile, onglet « Coran » (catalogue, inscription, suivi, révisions) en
  fr/en/ar/wo ; console admin, pages « Academy (comité) » et « Enseigner (Academy) ».
- **Démo** : `seed.py` ajoute un enseignant fictif validé (`enseignant@demo.nafar.test`) et deux
  parcours fictifs, un Hafs et un Warsh, même sur une base déjà remplie.

## 13. Nafar Connect — la communauté internationale

Salons de famille, de communauté et de région, messages, directs animés par les membres, signalements.
API : `app/api/connect.py` (préfixe `/connect`), tests : `tests/test_connect.py`.

- **Profil communauté** (`connect_profiles`) : un nom affiché et une ville ou région, jamais un numéro.
  Réservé aux adultes (déclaration « 18 ans ou plus ») et aux règles acceptées (`RULES_VERSION`) ; une
  nouvelle version des règles demande de les accepter à nouveau. Un enfant n'a jamais de compte.
- **Salons** (`rooms`, `room_members`, `room_bans`) : famille = toujours privé, entrée avec un code
  d'invitation (10 caractères sans 0/O ni 1/I, nouveau code possible, essais limités) ; communauté =
  public ou privé ; région = public, ouvert par la coordination de la région (`regional_room:create`)
  ou l'administration. Un propriétaire, des modérateurs nommés par lui, des membres. Une personne
  retirée ne peut pas revenir, même avec le code. Au plus 10 salons par personne.
- **Messages** (`room_posts`, `post_likes`) : texte seul, 1000 caractères, du plus récent au plus ancien.
  « J'aime » possibles (hors récitation, il n'y a pas de récitation dans un message). Trois
  signalements masquent un message jusqu'à la décision d'un modérateur ; un message retiré ou supprimé
  perd son texte.
- **Directs des salons** (`room_lives`, `room_live_likes`) : le propriétaire et les modérateurs animent,
  ou tous les membres si le salon l'autorise. Un seul direct à la fois par salon. Jamais enregistrés :
  le chemin MediaMTX est de type `live/` (jamais enregistré) et l'émetteur est coupé dès la fin
  (`purge_room_live_inputs`). Hors récitation : nombre de personnes qui écoutent et « J'aime » ; pendant
  une récitation (bouton de l'hôte) : aucun compteur, « J'aime » refusés, seule la Light silencieuse
  reste. Lecture par jeton signé, comme la grande scène (même fournisseur simulé `/sim-stream`).
- **Enfants** : un enfant peut apparaître dans un direct si l'hôte est son parent ou tuteur et accepte
  le texte d'accord (`CONSENT_TEXT_VERSION`, audité). Hors salon familial, le direct attend la
  validation d'un modérateur de la plateforme avant de pouvoir démarrer. Un tel direct n'est visible que
  des membres du salon, jamais dans les listes publiques.
- **Signalements** (`reports`) : message, direct, salon ou membre, avec un motif (dont « sécurité d'un
  enfant », traité en premier). Les modérateurs du salon voient les signalements de leur salon sans
  savoir qui a signalé ; une décision ferme tous les signalements du même contenu.
- **Modération de la plateforme** (`connect:moderate` : comité, administration, coordination régionale
  pour sa région) : valider les directs avec enfant, suspendre ou rouvrir un salon (motif obligatoire,
  directs arrêtés), traiter les signalements. Exclure une personne de toute la communauté demande la
  permission sur toute la plateforme (comité, administration).
- **Jamais de classement** : salons triés par nom, directs par heure, membres par nom ; le nombre de
  membres s'affiche sur un salon mais aucune liste n'est triée par taille, audience ou « J'aime ».
- **Interfaces** : appli mobile, onglet « Communauté » (anciennement « Découvrir » : directs, mes salons,
  salons publics, puis centres près de moi), salon, direct ; fr/en/ar/wo. Console admin, page
  « Communauté (modération) ».
- **Démo** : `seed.py` ajoute trois profils fictifs, un salon régional (Dakar), un salon communautaire
  (Diaspora Canada), un salon familial (code `DEMOFAMILLE`), quelques messages et un direct prévu.
- **Limites de cette version** : l'hôte diffuse depuis un encodeur (OBS, Larix) avec les paramètres
  RTMPS/SRT de `GET /connect/lives/{id}/ingest` ; la diffusion directement depuis la caméra du téléphone
  viendra ensuite. Pas de photos ni de vidéos dans les messages. Pas de « Surprise » (inviter un talent
  d'un salon sur la grande scène) pour l'instant.

## 14. Nafar Impact — soutien aux daaras et aux apprenants

Daaras vérifiés par le comité, leurs besoins, promesses de soutien **simulées**.
API : `app/api/impact.py` (préfixe `/impact`), tests : `tests/test_impact.py`.

- **Daaras** (`daaras`) : proposés par un adulte qui les représente (déclaration « 18 ans ou plus » et
  charte Impact acceptée, `CHARTER_VERSION`). Invisibles tant que le comité ou l'administration
  (`impact_project:verify`) ne les a pas validés, idéalement après une visite. Refus et suspension
  demandent une note. Personne ne valide un daara qu'il représente. La validation donne le rôle
  `school_rep` limité à ce daara (portée `school`), retiré en cas de suspension. Changer le nom ou le lieu
  d'un daara validé le renvoie au comité. Au plus 3 daaras par représentant.
- **Besoins** (`daara_needs`) : un titre, une catégorie (nourriture, Corans et fournitures, éclairage,
  eau, santé, abri, soutien aux enseignants, autre), un montant en FCFA et le **nombre** d'apprenants
  aidés. Chaque besoin est validé par le comité avant d'apparaître ; modifiable seulement avant. Au plus
  10 besoins en cours par daara. Un besoin sans promesse peut être retiré ; sinon le daara le clôture
  avec un **compte rendu** (ce qui a été fait), que les donateurs lisent. Le comité peut clôturer un
  besoin qui pose problème (note obligatoire) : les promesses sont alors annulées.
- **Promesses** (`pledges`) : **simulées**, aucun argent ne circule (`simulated = true`, refusées si les
  paiements ne sont plus simulés tant qu'un vrai prestataire n'est pas branché). Jamais au-delà de ce qui
  manque (ligne verrouillée + contrainte en base) ; l'objectif atteint ferme les promesses, une
  annulation rouvre le besoin. `Idempotency-Key` accepté. Le daara ne voit que le total, jamais qui a
  promis.
- **Enfants protégés** : aucune fiche d'élève, aucun nom ni photo d'enfant, nulle part dans le modèle.
- **Jamais de classement** : daaras par nom, besoins par date ; aucune liste triée par montant reçu. Le
  résumé (`/impact/summary`) ne donne que des totaux de la plateforme.
- **Interfaces** : appli mobile, « Mon espace » → « Nafar Impact » (besoins, daaras, mes promesses, mon
  daara : proposer, ajouter un besoin, compte rendu) ; fr/en/ar/wo. Console admin, page
  « Impact (daaras) » pour le comité.
- **Démo** : `seed.py` ajoute deux daaras fictifs validés avec des besoins ouverts, un daara et un besoin
  en attente du comité (comptes `daara@` et `daara2@demo.nafar.test`).
- **Limites de cette version** : pas de vrais paiements (Wave, Orange Money, carte viendront avec un
  prestataire et un cadre légal) ; pas de photos (même sans enfant) ; pas de parrainage individuel
  d'apprenant, par choix, pour protéger les enfants.

## 15. Nafar Watch — vidéos de récitation et récitals en direct

L'accueil de l'appli devient un fil de vidéos de récitation, et l'onglet Live liste les récitals que
chacun peut lancer. API : `app/api/watch.py` (préfixe `/watch`) et `app/api/recitals.py` (préfixe
`/recitals`), migration `0015`, tests : `tests/test_watch.py`, `tests/test_recitals.py`.

- **Vidéos** (`clips`) : envoyées en morceaux (tus, reprise après coupure), 3 s à 10 min, 400 Mo au plus,
  avec la riwaya (Hafs ou Warsh, jamais mélangées) et, si on veut, la sourate et les versets (vérifiés).
  Le worker (`clips`) fait la copie regardable avec ffmpeg (H.264 720p, `+faststart`, toutes les
  métadonnées retirées, image d'aperçu) puis supprime l'original. **Une personne** vérifie chaque vidéo
  (`clip:review` : équipe média, comité, administration) avant qu'elle n'apparaisse ; refuser demande une
  note que l'auteur lit. Trois signalements renvoient une vidéo publiée en vérification.
- **Enfants protégés** : si un enfant récite, le parent ou tuteur coche le consentement ; la vidéo devient
  **son seul**, aucune image n'est conservée, pas même l'aperçu.
- **Fil** : par date uniquement (« Pour toi » ou « Abonnements »), jamais par popularité. Vues, j'aime,
  commentaires et « garder » sont permis : une vidéo est une rediffusion, pas une récitation en cours.
  Liens vidéo signés et courts.
- **Talents** : page publique (présentation, vidéos, récitals à venir, abonnés). Le comité peut marquer un
  talent « vérifié » avec une note « comment il a été découvert » (tournée, concours…). Aucun classement.
- **Récitals** (`recitals`) : un hôte (profil Communauté, adulte) fixe le titre, la date, la riwaya, le
  **nombre de places** (1 à 50 000), qui peut venir (tout le monde, ses abonnés, sur code) et qui peut
  parler (personne, sur demande, sur invitation). Les places ne dépassent jamais la capacité (ligne
  verrouillée + contrainte) ; quand c'est plein, les suivants attendent dans une file et entrent dès
  qu'une place se libère.
- **Régie** (hôte et modérateurs) : passer en direct, terminer, mode « récitation » (chat en pause,
  compteur caché, seules les Lumières silencieuses), accepter ou refuser les demandes de parole (micro
  seul pour un enfant), couper un micro, faire descendre, inviter quelqu'un du public, bloquer, nommer un
  modérateur, fermer les entrées, mode lent du chat, mots interdits, ajouter des places, nouveau code.
  Au plus 8 personnes sur scène.
- **Interfaces** : appli mobile, menu Accueil (vidéos) · Live · + (publier une vidéo, lancer un récital) ·
  Événements · Moi (Communauté et Coran s'ouvrent depuis Moi) ; fr/en/ar/wo. Console admin, page
  « Vidéos (vérification) ».
- **Démo** : `python -m tools.seed_watch_demo` ajoute quatre talents fictifs (personne ne peut se
  connecter avec) et trois vidéos d'exemple : un lent mouvement dans une illustration (`tools/demo/`), sans
  son, sans visage. Le fil étant par date, elles restent après les vraies vidéos. Une ancienne démo est
  remplacée. Aucun récital : Live ne montre que ceux des vraies personnes.
- **Filmer et Talents** : « Filmer une vidéo » ouvre la caméra (`image_picker` ; sur le web, l'appareil photo
  du téléphone), puis l'auteur choisit « Ajouter dans Talents » (`clips.in_talents`, migration `0024`,
  `PUT /watch/clips/{id}/talents`). `GET /watch/talents` liste les personnes avec leurs vidéos Talents, la
  plus récente d'abord. Ces vidéos passent aussi dans le fil, après la même vérification humaine.
- **Texte du Coran sous les vidéos** (`app/api/quran.py`, `GET /quran/verses`) : texte arabe uthmani
  (lecture Hafs) et traductions publiées (français : Hamidullah ; anglais : Saheeh International), tirés du
  paquet npm `quran-json` 3.1.2 (CC BY-SA 4.0, sources quranenc.com et tanzil.net) par
  `tools/gen_quran_text.py`, qui vérifie 114 sourates, 6 236 versets et le nombre de versets de chaque
  sourate. Rien n'est généré. Le wolof retombe sur le français, l'arabe n'a pas de traduction. **Aucun
  texte Warsh** dans cette source : sous une vidéo Warsh, l'appli montre seulement la référence, jamais le
  texte Hafs. À vérifier avant une sortie publique : les conditions d'usage des traductions de tanzil.net.
- **Fil plus vivant** : filtres (riwaya, sourate, jeunes talents), bandeau « en direct maintenant »,
  partage (WhatsApp et autres, lien `/#/feed/clips/<id>` ; `PUBLIC_APP_URL` pour l'appli installée),
  page Explorer (talents vérifiés par ordre alphabétique, sélections de l'équipe). Les **sélections**
  (`clip_collections`, migration `0016`) sont faites par `clip:review` dans la console (page Vidéos),
  dans l'ordre choisi par l'équipe, jamais par popularité.
- **Limites de cette version** : le son d'un récital en direct est simulé (tonalité de test) tant que
  la diffusion réelle n'est pas branchée ; la publication depuis la caméra du téléphone (WHIP) viendra
  ensuite ; les versets ne défilent pas encore au rythme de la voix (aucun minutage par verset).

## 16. Premier lancement et design en mouvement

- **Pages d'accueil** (`/welcome`, appli) : quatre pages avant la connexion, sur des images d'ambiance qui
  bougent lentement (illustrations faites pour le prototype, personne reconnaissable, aucun enfant de
  face), avec un ciel étoilé discret. « Commencer » mène à l'inscription, « J'ai déjà un compte » à la
  connexion. Vues une seule fois par téléphone.
- **« Qu'est-ce qui vous touche ? »** (`/interests`) : après la première connexion, la lecture préférée
  (Hafs, Warsh ou les deux, qui devient le filtre de départ du fil) et des centres d'intérêt (récitations,
  jeunes talents, récitals en direct, apprendre, daaras, grandes soirées). Gardé sur le téléphone
  seulement (`shared_preferences`, `lib/core/prefs/app_prefs.dart`), modifiable dans Réglages ; les
  centres d'intérêt serviront aux notifications.
- **Mouvement** : écran de démarrage animé, transitions de pages douces (zoom-fondu ; iOS garde le
  glissement natif). Toute animation passe par `NafarMotion.of` : coupée si le téléphone demande moins
  d'animations.
- **Constellation des Lumières** : dans un récital, chaque Lumière devient une étoile reliée aux autres ;
  la vôtre brille en or. Silencieuse, et immobile pendant la récitation.

## 17. Vrai direct : téléphone, OBS et replays

Migration `0017`, tests `tests/test_replays.py` (serveur) et `test/watch_test.dart` (appli).

- **Deux façons de diffuser** (choisies à la création du récital) :
  - **depuis le téléphone** de l'hôte (`broadcast = phone`) : WebRTC, norme WHIP pour envoyer et WHEP
    pour regarder (MediaMTX). Caméra et micro, ou le son seul.
  - **depuis un logiciel** comme OBS (`broadcast = encoder`) : RTMP ou SRT, lecture HLS signée.
  Les deux modes peuvent **garder un replay** (`keep_replay`, migration `0021`) : MediaMTX enregistre
  aussi le WebRTC.
- **Adresse d'envoi** (`GET /recitals/{id}/ingest`) : réservée à l'hôte, recalculée à chaque fois,
  jamais gardée ni mise en cache, inscrite au journal. Elle vaut un mot de passe.
- **Lecture** : `POST /recitals/{id}/playback` donne `webrtc_url` (WHEP) pour un récital envoyé du
  téléphone, sinon le lien HLS signé. Seules les personnes qui ont une place la reçoivent. Les deux
  liens expirent et ne contiennent aucune donnée personnelle.
- **Replay** (`app/services/replays.py`, tâche `replays` du worker) : après la fin, attendre que le
  fichier d'enregistrement de MediaMTX soit stable, prendre le plus long, le copier une fois (6 Go au plus), puis en faire une vidéo de l'hôte (`clips.recital_id`) qui suit le
  chemin normal : métadonnées retirées, **son seul si un enfant a été sur scène**, puis **vérification
  par une personne** avant publication. Ensuite l'entrée et ses enregistrements sont supprimés chez le
  serveur. États : `waiting`, `downloading`, `imported`, `none`, `failed`.
- **Appli** : `lib/features/watch/data/webrtc_live.dart` (`flutter_webrtc`), panneau « Diffusion » dans
  la régie, lecture image et son dans le récital, bouton « Voir le replay », badge « Replay » dans le fil.
  En simulation (staging), la caméra s'allume chez l'hôte mais rien n'est envoyé.
- **À faire avant le vrai direct** : sur iPhone et Android, les autorisations caméra et micro quand les
  dossiers natifs seront générés (la version web les demande déjà au navigateur).


## 18. Grande soirée sans chaos

Né de Dakar Arena (13 décembre 2026) : personne ne doit faire la route vers une salle pleine.

- **Vagues d'arrivée** (`arrival_waves`, migration 0018) : l'équipe découpe l'ouverture par porte et par
  créneau, avec une capacité par vague. À la confirmation d'une place, `app/services/night.py`
  donne au billet la première vague qui a encore de la place (UPDATE conditionnel, jamais de
  dépassement) ; une place rendue libère sa vague. Le billet affiche « porte B, entre 16 h et 16 h 30 ».
- **État des portes** : calculé à partir des entrées scannées (ouvert, se remplit dès 70 %, plein dès
  95 %). Le responsable du lieu peut forcer ouvert, plein ou fermé avec un message
  (`PUT /event-venues/{id}/door`, permission `VENUE_REPORT`). Le forçage gagne toujours.
- **Ce soir** (`GET /events/{id}/tonight`, public, cache 15 s, aucune donnée personnelle) : jauge par
  lieu en pas de 5 %, « complet », centres partenaires avec écran géant (`screening`), lien du direct.
  L'appli l'affiche sur la page de l'événement 36 h avant et 12 h après le début, se rafraîchit toutes les
  30 s et dit clairement « sans billet, ne venez pas, regardez d'ici ou dans un centre ».
- **Console** : sur la page d'occupation d'un lieu, gestion des vagues, des portes et de l'écran géant
  (`NightControls`).

## 19. Grande scène : co-hôte, Surprise, moments forts, Relais

- **Co-hôte** (`recitals.cohost_id`, `cohost_accepted`, migration 0019) : l'hôte invite une personne qui a
  un profil communautaire ; une fois qu'elle accepte, elle tient la régie avec lui (récitation, parole,
  blocages, Surprise, moments forts) mais ne lance ni ne termine le récital et ne change pas les places.
  Tout le monde voit « Animé par X avec Y ». Bloquer le co-hôte le retire.
- **Surprise** (`speak_requests.surprise_from`) : pendant le direct, la régie voit les personnes en
  direct en ce moment dans un salon public ou un autre récital public (par nom, jamais par audience)
  et peut en inviter une sur scène. Rien ne se passe tant qu'elle n'accepte pas ; pour un enfant, le
  parent accepte avec son accord et l'enfant est entendu caméra coupée. L'invité n'a pas besoin de place
  pour regarder une fois sur scène. `GET /recitals/invitations` liste mes invitations (scène, Surprise,
  co-animation), affichées en haut de l'onglet Live.
- **Moments forts** (`recital_highlights`) : la régie marque un moment juste après qu'il a eu lieu
  (30 s en arrière par défaut, 60 s de durée). Après le récital, au moment où le replay est traité, chaque
  moment est recoupé dans la copie déjà nettoyée (`app/services/highlights.py`), devient une vidéo de
  l'hôte (`clips.kind = highlight`) qui repasse par le traitement normal puis par la **vérification
  humaine** avant le fil. Sans replay, les moments sont « sans replay ». Jamais choisis par les chiffres.
- **Relais** : sur la grande scène, une route animée de ville en ville (`relay_route.dart`), la ligne dorée
  avance jusqu'à la ville au micro ; cachée pendant la récitation et immobile si le téléphone demande
  moins d'animations.

## 20. Notifications, rappels et carte des tournées

- **Notifications dans l'appli** (`notifications`, `notification_prefs`, migration 0020) : direct d'une
  personne suivie, nouvelle vidéo validée d'une personne suivie, rappel, invitation (scène, Surprise,
  co-animation). Une seule notification par personne, type et objet (contrainte unique). La cloche du
  fil et de l'onglet Live montre le nombre de non lues ; Réglages > Notifications coupe chaque type.
- **Envoi aux abonnés par lots** (`notification_fanouts`, `app/services/notify.py`) : l'API ne fait
  qu'enregistrer « prévenir les abonnés de X » ; le worker (job `notified`) parcourt les abonnés par lots
  de 5 000 (curseur sur l'id), en respectant les préférences. Ainsi un talent très suivi ne bloque pas
  la requête qui lance le direct. Les récitals sur invitation ne préviennent personne.
- **Rappels** (`reminders`) : « Me le rappeler » sur un récital prévu (10 min avant) ou un événement à
  venir (30 min avant), et tout de suite quand le récital démarre. Purge des notifications après 60 jours.
- **Push téléphone plus tard** : il faut l'étape App Store / Play Store (APNs, FCM). Tout est prêt côté
  serveur ; le réglage le dit.
- **Tournées** (`tours`, `tour_stops`, `tour_stop_talents`) : l'équipe (permission `clip:review`) crée
  une tournée et ses étapes (ville, lieu, coordonnées, date, résumé, lien vers un événement) et relie
  les talents rencontrés, seulement s'ils ont un profil vérifié ; un talent qui perd sa vérification
  disparaît de la carte. Page admin `/tours`. Dans l'appli, Explorer > Tournées : carte dessinée du
  Sénégal et de la Gambie (contours Natural Earth 1:50m, domaine public, `outline_data.dart`), route
  dorée tracée étape après étape (immobile si le téléphone demande moins d'animations), étapes à
  l'étranger listées à part. Ordre des étapes = dates, jamais un classement.


## 21. Vidéo auto-hébergée et Coran à écouter

- **Infrastructure gratuite** : MediaMTX (directs), FFmpeg (compression, miniatures), Caddy (HTTPS et
  contrôle des liens), disque local (stockage) ; Cloudflare Stream et R2 retirés. Configuration :
  `deploy/staging/mediamtx.yml`, `compose.yml` (service `mediamtx`, volume `recordings`),
  `Caddyfile` (`live.<domaine>`), `install-video.sh`. Guide : `deploy/README.md`.
- **Vidéos privées** (`clips.private`, statut `private`, migration `0021`) : visibles par leur auteur
  seul, sans vérification ; les rendre publiques les envoie d'abord à la vérification
  (`PUT /watch/clips/{id}/visibility`). **Quotas** : `NAFAR_UPLOAD_QUOTA_MB` par membre
  (`GET /watch/quota`), et les envois attendent sous `NAFAR_MIN_FREE_DISK_MB` libres (erreur 507).
- **Lecture des fichiers** : depuis le disque avec Range (on avance dans la vidéo sans tout charger en
  mémoire), ou redirection vers un lien temporaire S3.
- **Le Coran à lire et écouter** (appli : `lib/features/mushaf/`, routes `/quran/read` et
  `/quran/read/:sourate`) : les 114 sourates, texte vérifié Hafs et traduction, voix humaines
  diffusées gratuitement (`GET /quran/reciters`, `app/data/reciters.json`) : EveryAyah.com (un fichier
  par verset, Hafs : le verset récité est surligné, un appui lance depuis ce verset, basmala avant le
  premier verset sauf Al-Fatiha et At-Tawba) et MP3Quran.net (un fichier par sourate, Warsh : les
  fichiers Warsh d'EveryAyah suivent le découpage Hafs, donc non retenus). NAFAR ne garde aucune
  copie, cite la source, ne fait rien payer ; les droits restent aux récitateurs. Jamais de voix de
  synthèse ; Hafs et Warsh jamais mélangés ; pas de texte Hafs sous une récitation Warsh.

## 22. Le Coran en livre 3D

- **Écran** `mobile/lib/features/mushaf/presentation/quran_book_screen.dart` (route `/quran/book?page=`), ouvert depuis « Le Coran » (carte du haut) et depuis une sourate Hafs (« Voir dans le livre »). Le livre s'ouvre dans la lumière, la couverture tourne sur le dos (à droite, comme un mushaf), les pages se tournent en glissant vers la droite. Tout est dessiné par Flutter (`Transform` en perspective), sans moteur 3D. Couverture et fond de nuit : images Higgsfield, sans aucune écriture (`assets/images/quran-cover.webp`, `quran-night.webp`).
- **Pages** : les 604 pages du mushaf de Médine (Hafs). `GET /quran/pages` donne le premier verset de chaque page (quran-meta, MIT), `GET /quran/page/{n}` le texte vérifié de la page avec ses traductions, le juz et les titres de sourate. La basmala vient du même texte vérifié (1:1). La taille du texte s'ajuste pour que la page tienne entière : le texte coranique n'est jamais coupé.
- **Verset en lumière** : un verset touché s'allume. Le panneau montre le verset en grand, son sens en français (Hamidullah), en anglais (Saheeh International) ou en wolof (Sëriñ Seexunaa Lóo Ngaabu), et propose : écouter (récitateur humain, jusqu'à la fin de la sourate, la page suit la voix), répéter ×3 pour apprendre, écouter le sens (`GET /quran/meaning-voices` : voix humaines seulement, aujourd'hui l'anglais d'Ibrahim Walk sur EveryAyah ; pas de voix de synthèse).
- **Wolof** : `tools/gen_quran_wolof.py` → `app/data/quran_text_wo.json.gz`. Un verset wolof n'est gardé que si son numéro est unique dans la source et si le français imprimé à côté correspond au verset français vérifié : 6 117 versets sur 6 236. Pour les autres, l'appli dit que la traduction arrive.
- **Warsh** : pas de texte Warsh vérifié, donc pas de livre Warsh. Le Warsh s'écoute depuis la liste des sourates.

## 23. Direct en plein écran, invités vus et entendus

- **Le direct ne s'arrête plus en changeant d'écran.** L'envoi WHIP (`whipPublisherProvider`) et son
  état (`onAirProvider`, `features/watch/application/on_air.dart`) vivent aussi longtemps que l'app.
  Avant, quitter la régie coupait l'envoi (constaté dans les journaux MediaMTX : publication fermée
  12 s après le départ). L'envoi s'arrête seulement avec Arrêter, à la fin du récital, ou quand
  l'invité quitte la scène (`syncOnAir`).
- **Plein écran** (`LiveStageScreen`, ouvert par-dessus tout avec `Navigator` racine) : l'image de
  l'hôte remplit l'écran, les invités sont en tuiles sur le côté, le chat est par-dessus. L'hôte voit
  son propre aperçu (jamais son propre flux : pas d'écho). Les autres jouent le WHEP de l'hôte et
  réessaient toutes les 4 s tant que l'hôte n'envoie pas.
- **Invités** : `POST /recitals/{id}/speak/ingest` (invité sur scène, direct en cours) crée un chemin
  MediaMTX `live/<hex>` non enregistré (`speak_requests.media_ref`, migration 0022) et rend l'adresse
  WHIP (secrète, `no-store`). `media_gate.live_open` l'accepte tant que la demande est `on_stage` et le
  récital en direct. `GET /speakers` donne `whep_url` aux gens à l'intérieur et `is_me` à l'invité.
  Retrait de la scène, départ ou fin : l'envoi de l'invité est coupé (`disconnect`).
- **Mineurs** : `camera_allowed` est faux, l'app n'ouvre que le micro ; les tuiles d'un enfant
  n'affichent jamais d'image. Un invité que l'hôte a coupé est muet pour tous (pistes audio
  désactivées chez les spectateurs, micro coupé chez lui).
- **Son sur iPhone (web)** : Safari ne joue un son qu'après un toucher, et flutter_webrtc ajoute son
  élément `<audio>` après l'arrivée du flux. `data/page_audio*.dart` relance les éléments en pause au
  toucher, et la puce « Touchez pour le son » s'affiche tant qu'un son attend.
- **Réseaux qui bloquent l'UDP** : MediaMTX écoute aussi en TCP sur 8189 (`webrtcLocalTCPAddress`).

## 24. Suivi du Coran et hors connexion

- **Suivi de lecture et mémorisation** (`features/quran_progress`) : tout reste sur le téléphone
  (`SharedPreferences`, clé `nafar.quran_progress`), rien n'est envoyé au serveur.
  - Le livre enregistre la page ouverte et le verset touché : c'est la carte « Reprendre ».
  - Les pages lues chaque jour (90 jours gardés) donnent l'objectif du jour et les jours d'affilée.
  - Un verset peut être « J'apprends » ou « Appris » (panneau du livre, appui long sur la page d'une
    sourate). Un verset appris revient à réviser après 1, 3, 7, 14, 30, 60 puis 120 jours ; « À revoir »
    le remet au lendemain.
- **Hors connexion** (`core/offline`, `features/offline`) :
  - `OfflineFiles` : fichiers de l'app sur Android et iPhone (`path_provider`), Cache Storage du
    navigateur dans l'app web (lu en `blob:` préparé avant le toucher, pour Safari).
  - `OfflineTextInterceptor` garde chaque texte du Coran lu (`/quran/*`, `/academy/surahs`) et le rend
    sans réseau.
  - Télécharger une sourate garde la récitation complète du récitateur choisi (avec la basmala) et,
    pour Hafs, son texte, son sens et ses pages du livre. `OfflineFirstPlayer` joue la copie du
    téléphone quand elle existe.
  - Les vidéos du fil se téléchargent dans l'app seulement (lecture sur l'écran « Hors connexion »).
  - App web : `web/nafar_sw.js` garde la dernière version des fichiers du site pour l'ouvrir sans
    réseau (réseau d'abord, copie ensuite). Les récitateurs dont le site refuse le téléchargement
    depuis un navigateur (CORS) restent écoutables en ligne.

## 25. Concours en direct

- **Un concours vit dans un live** (`app/api/gatherings.py`, `gatherings` et `contest_ballots`, migration
  0026) et n'arrête jamais la diffusion. Étapes : `inviting`, `performing`, `finished`, `voting`,
  `closed`, `winner` (ou `cancelled`). Tout passe par `GET` et `POST /recitals/{id}/contest`.
- **Créer** (`/live/contest`, bouton Concours de Talents, ou « + ») : nom, 2 à 8 personnes choisies par
  leur nom, maintenant ou plus tard. L'app crée le live, envoie les invitations et ouvre la régie. On
  peut aussi inviter avant le direct, ajouter quelqu'un ou réinviter tant que les passages n'ont pas
  commencé. L'invité n'a pas besoin de place. Adultes seulement (`contest_adults_only`).
- **Passages** : l'action `turn` donne la parole à une personne et coupe le micro des autres
  participants (`speak_requests.muted`) ; sans personne, ou à la fin des passages, plus aucun micro
  n'est coupé. Chacun rallume le sien.
- **Vote** : ouvert par la modération, un bulletin par compte présent dans le live, jamais pour les
  participants ni la modération. Votes, notes et mots ne sont rendus qu'à la modération, sans les noms
  des votants et sans tri des participants : pas de classement entre récitateurs. Les lumières ne
  comptent pas.
- **Gagnant** : choisi par la modération, pas calculé. Son nom s'affiche en grand chez toutes les
  personnes dans le live (`ContestMoments`), puis reste dans le bandeau.

## 26. Mon compte, blocage, confidentialité

- **Compte** (`app/api/account.py`, `/me/settings/account`) : `PATCH /me` (nom, langue),
  `POST /me/password` (ferme les autres sessions, rend le nouveau jeton), `POST /me/delete` (mot de passe
  redemandé, ou code par SMS `POST /me/delete/code` si le compte n'en a pas ; immédiat et définitif).
- **Suppression** : ce qui identifie la personne ou vient d'elle part (nom, téléphone, e-mail, vidéos et
  fichiers, messages, commentaires, profil, candidatures, places). La ligne `users` reste, sans nom, car
  le journal d'audit et les fiches des autres y renvoient. Refus : dernier administrateur
  (`last_admin`), personne encore dans la salle (`holder_inside`). Toute requête qui écrit tient la
  ligne `users` en `FOR KEY SHARE` (`deps.py`) et la suppression en `FOR UPDATE` : rien n'arrive après.
- **Blocage** (`user_blocks`, migration 0028, `app/services/blocks.py`) : vaut dans les deux sens pour
  les vidéos, commentaires, messages, la recherche et les lives, par un lien direct aussi (404). Le profil
  reste visible, sans vidéos, pour pouvoir débloquer. Les modérateurs voient ce qu'ils modèrent. La personne bloquée n'est
  pas prévenue. Toute nouvelle liste de contenus de membres doit filtrer avec `blocks.hidden`.
- **Signaler une vidéo** : menu « … » du fil (`POST /watch/clips/{id}/report`).
- **Messages d'erreur** : l'appli n'affiche jamais le `message` du serveur (anglais, pour les
  développeurs) ; un `code` inconnu donne un texte général dans la langue de l'appli (`error_view.dart`).
- **Langue** : celle du téléphone au premier lancement (français si elle n'est pas proposée), puis celle
  choisie, aussi envoyée au serveur pour ses messages.
