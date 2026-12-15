# Déploiement de test (staging) pour le pilote régional

Un seul serveur, Docker Compose, HTTPS automatique (Caddy + Let's Encrypt).
Les fournisseurs réels se branchent par variables d'environnement ; tant qu'un drapeau
`NAFAR_*_SIMULATED` vaut `true`, rien ne sort de la plateforme.

| Rôle | Fournisseur (pilote) | Pourquoi |
|---|---|---|
| SMS de connexion et notifications | **Twilio** (tous les pays) ; **Orange Sénégal** en option pour les +221 | Connexion possible depuis n'importe quel pays (Canada compris), protection anti-fraude SMS côté Twilio |
| Vérification anti-robot avant un SMS | **Cloudflare Turnstile** (gratuit) | Chaque SMS coûte : on bloque les robots avant l'envoi |
| Fichiers audio anonymisés des auditions | **Cloudflare R2** (compatible S3, bucket privé) | Pas de frais de sortie ; seule la copie anonymisée quitte le serveur |
| Direct vidéo/audio | **Cloudflare Stream** (RTMPS ou SRT en entrée, HLS en sortie) | URL de lecture signées, enregistrement pour les replays |
| Serveur | Un VPS Linux en Europe de l'Ouest (Paris ou Francfort), 4 vCPU / 8 Go | Proche du Sénégal en latence, simple à opérer |

Les paiements restent simulés pendant le pilote.

## 1. Comptes à créer (par le porteur du projet)

Chaque compte est au nom de NAFAR ; les clés ne passent jamais par une discussion ni par le dépôt Git,
elles vont uniquement dans `deploy/staging/.env` sur le serveur.

1. **Twilio** : compte, puis *Messaging → Services* (un service « NAFAR »), *Geo permissions* :
   autoriser les pays visés (Sénégal, Canada, France, …) et activer *SMS Pumping Protection*.
   Récupérer `Account SID`, `Auth Token`, `Messaging Service SID`.
2. **Cloudflare** (un seul compte pour Turnstile, R2 et Stream) :
   - *Turnstile* : un widget pour les noms d'hôte `api.<domaine>` et `admin.<domaine>` → `site key`
     et `secret key` ;
   - *R2* : un bucket privé `nafar-pilot-media` et un jeton API R2 (lecture/écriture sur ce bucket seul) ;
   - *Stream* : activer l'abonnement, un jeton API avec `Stream:Edit`, le code client (`customer-…`
     visible dans les URL de lecture) et une clé de signature :
     `curl -X POST -H "Authorization: Bearer <jeton>" https://api.cloudflare.com/client/v4/accounts/<compte>/stream/keys`
     (garder `id` et `pem`).
3. **Orange Sénégal** (facultatif, plus tard) : contrat « SMS Sénégal » sur developer.orange.com,
   puis `NAFAR_SMS_ROUTES=+221:orange,*:twilio`. Orange n'envoie qu'aux numéros sénégalais.
4. **Serveur** : un VPS Ubuntu 24.04 avec Docker, et un nom de domaine dont `api.` et `admin.`
   pointent vers son adresse IP. Si le domaine est chez Cloudflare, laisser ces deux entrées en
   **DNS seulement** (nuage gris) : sinon l'API ne voit que les adresses de Cloudflare et les limites
   par adresse IP (SMS, connexion) s'appliqueraient à tout le monde à la fois.

## 2. Première mise en route

```sh
git clone https://github.com/pds98/nafar.git /opt/nafar && cd /opt/nafar/deploy/staging
cp .env.example .env && chmod 600 .env   # remplir chaque valeur
docker compose up -d --build
docker compose logs -f api               # « Application startup complete »
```

L'API refuse de démarrer s'il manque une clé (message `Missing provider settings: …`) :
c'est voulu, mieux vaut un arrêt net qu'un SMS perdu.

Premier administrateur : la personne se connecte une fois depuis l'appli (téléphone + code SMS),
puis sur le serveur :

```sh
docker compose exec api python -m tools.grant_role +221771234567 platform_admin
```

Les autres rôles (comité, équipe média d'un événement, gérant de lieu…) se donnent ensuite depuis
la console admin. Ne pas lancer `seed.py` sur le serveur du pilote : il sert aux démonstrations.

Sur un serveur **de test** seulement, pour que l'accueil vidéo et le Live ne soient pas vides
(talents et vidéos fictifs, sans voix) :

```sh
docker compose exec api python -m tools.seed_watch_demo
```

## 3. Vérifications après déploiement

- `https://api.<domaine>/health` → `"simulated": {"sms": false, "streaming": false, …}` ;
- `https://api.<domaine>/config/public` → `"captcha_required": true` ;
- connexion depuis l'appli avec un numéro +221 et un numéro +1 : la vérification anti-robot
  s'affiche, puis le SMS arrive ;
- console admin → un événement → Direct → « Paramètres de l'encodeur » : coller l'URL RTMPS et la
  clé dans OBS (son + image fixe NAFAR), lancer, puis écouter depuis l'appli ;
- une audition de test : elle passe « prête » et le fichier apparaît dans le bucket R2 sous `anon/`.

## 3 bis. Tester l'appli sur un téléphone sans magasin d'applis

Le service `app` sert la version web de l'appli mobile (même code Flutter) sur `https://app.<domaine>`.
Sur iPhone : l'ouvrir dans Safari, puis Partager → « Sur l'écran d'accueil ». Sur Android : Chrome →
« Ajouter à l'écran d'accueil ».

- `app.<domaine>` doit figurer dans `NAFAR_CORS_ORIGINS`, sinon l'appli n'atteint pas l'API ;
- connexion : « E-mail et mot de passe » (aucun SMS nécessaire), ou « S'inscrire » pour un compte de test ;
- le premier `docker compose up -d --build app` télécharge Flutter (environ 1 Go) : compter 5 à 10 minutes ;
- limites du web : pas de notifications, pas de caméra pour le contrôle d'entrée ; l'audio d'une
  audition est envoyé depuis la mémoire du navigateur (fichiers modestes).

Pour une vraie appli iPhone (TestFlight), il faut un compte Apple Developer (99 $ par an) et un Mac
ou un service de compilation en ligne.

## 4. Exploitation

- **Mise à jour** : `git pull && docker compose up -d --build` (les migrations passent au démarrage de l'API).
- **Sauvegardes** : `backup.sh` chaque nuit (cron), 14 jours conservés ; copier aussi hors du serveur.
  Les copies anonymisées des auditions sont dans le bucket. Le volume `media` ne garde que les envois
  en cours (quelques minutes avant anonymisation) : après une restauration, les auditions dont
  l'envoi n'était pas encore traité passent en « refusée (illisible) » et le candidat les renvoie.
- **Journaux** : `docker compose logs --since 1h api worker`. Les numéros y sont masqués et les codes SMS
  ne sont jamais écrits.
- **SMS en échec** : la table `notification_outbox` garde `attempts` et `last_error` (3 essais au plus,
  sauf numéro refusé : échec immédiat).
- **Fichiers à supprimer** : une audition retirée ou un accord révoqué met ses fichiers dans
  `storage_deletions` ; ils sont effacés juste après, et le worker réessaie tant que le bucket refuse.
- **Entrées Cloudflare orphelines** : si la création d'un direct échoue après que Cloudflare a créé
  l'entrée, l'API tente de la supprimer ; en cas d'échec, l'identifiant est dans les journaux
  (« orphan Cloudflare live input »). Toutes les entrées NAFAR sont nommées `NAFAR <événement> …`
  dans le tableau de bord Stream : un contrôle mensuel suffit pendant le pilote.
- **Directs** : l'entrée Cloudflare et ses enregistrements sont supprimés
  `NAFAR_STREAM_RETENTION_DAYS` jours (30 par défaut) après la fin du direct ; exporter avant les
  replays validés.
- **Couper un fournisseur en urgence** : remettre `NAFAR_SMS_SIMULATED=true` (ou `STREAMING`) puis
  `docker compose up -d`. Hors `dev`, les codes ne sont alors plus affichés : la connexion par SMS
  s'arrête, la connexion par mot de passe continue.

## 5. Limites connues du pilote

- Un seul serveur : pas de haute disponibilité (acceptable pour un pilote régional).
- Le direct Cloudflare Stream attend une piste vidéo : l'encodeur envoie une image fixe avec le son.
- Les applis mobiles de test pointent vers `https://api.<domaine>` (la version web est construite par le service `app`) :
  `flutter build apk --dart-define=API_BASE_URL=https://api.<domaine> --dart-define=TICKET_KEY_ID=<id>`.
