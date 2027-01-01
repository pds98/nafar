# Déploiement de test (staging) pour le pilote régional

Un seul serveur, Docker Compose, HTTPS automatique (Caddy + Let's Encrypt).
Les fournisseurs réels se branchent par variables d'environnement ; tant qu'un drapeau
`NAFAR_*_SIMULATED` vaut `true`, rien ne sort de la plateforme.

| Rôle | Fournisseur (pilote) | Pourquoi |
|---|---|---|
| SMS de connexion et notifications | **Twilio** (tous les pays) ; **Orange Sénégal** en option pour les +221 | Connexion possible depuis n'importe quel pays (Canada compris), protection anti-fraude SMS côté Twilio |
| Vérification anti-robot avant un SMS | **Cloudflare Turnstile** (gratuit) | Chaque SMS coûte : on bloque les robots avant l'envoi |
| Vidéos, miniatures, auditions | **Disque du serveur** (gratuit) ; bascule possible vers tout stockage compatible S3 (MinIO, Garage…) | Rien à payer au départ ; une seule variable pour migrer |
| Directs (OBS et caméra du téléphone) | **MediaMTX** (libre, auto-hébergé) : RTMP/SRT depuis OBS, WebRTC depuis le téléphone, HLS et WebRTC pour regarder | Gratuit, ne transcode pas (peu de CPU), enregistre pour les rediffusions |
| Compression et miniatures | **FFmpeg**, dans le worker, une vidéo à la fois | Pas de pic de CPU pendant les directs |
| HTTPS et diffusion | **Caddy** (Let's Encrypt automatique) | Vérifie chaque lien de lecture auprès de l'API avant de servir le direct |
| Serveur | Un VPS Linux (4 vCPU / 8 Go / 75 Go suffisent pour le pilote) | Simple à opérer |

Aucun service payant n'est obligatoire : SMS et anti-robot ne servent qu'à la connexion par téléphone
(la connexion par e-mail et mot de passe marche sans eux).

Les paiements restent simulés pendant le pilote.

## 1. Comptes à créer (par le porteur du projet)

Chaque compte est au nom de NAFAR ; les clés ne passent jamais par une discussion ni par le dépôt Git,
elles vont uniquement dans `deploy/staging/.env` sur le serveur.

1. **Twilio** : compte, puis *Messaging → Services* (un service « NAFAR »), *Geo permissions* :
   autoriser les pays visés (Sénégal, Canada, France, …) et activer *SMS Pumping Protection*.
   Récupérer `Account SID`, `Auth Token`, `Messaging Service SID`.
2. **Cloudflare Turnstile** (gratuit, facultatif tant que les SMS sont simulés) : un widget pour les
   noms d'hôte `api.<domaine>` et `admin.<domaine>` → `site key` et `secret key`.
3. **Orange Sénégal** (facultatif, plus tard) : contrat « SMS Sénégal » sur developer.orange.com,
   puis `NAFAR_SMS_ROUTES=+221:orange,*:twilio`. Orange n'envoie qu'aux numéros sénégalais.
4. **Serveur** : un VPS Ubuntu 24.04 avec Docker, et un nom de domaine dont `api.`, `admin.`, `app.`
   et `live.` pointent vers son adresse IP (en attendant un domaine : `*.<ip-avec-tirets>.sslip.io`). Si le domaine est chez Cloudflare, laisser ces entrées en
   **DNS seulement** (nuage gris) : sinon l'API ne voit que les adresses de Cloudflare et les limites
   par adresse IP (SMS, connexion) s'appliqueraient à tout le monde à la fois.

5. **E-mail** (codes « Mot de passe oublié ? ») : une adresse Gmail pour NAFAR, avec la validation en
   deux étapes, puis un *mot de passe d'application* (https://myaccount.google.com/apppasswords).
   N'importe quel autre serveur SMTP convient (`NAFAR_SMTP_*`).

## 2. Première mise en route

```sh
git clone https://github.com/pds98/nafar.git /opt/nafar && cd /opt/nafar/deploy/staging
cp .env.example .env && chmod 600 .env   # remplir chaque valeur
./install-video.sh live.<domaine> <adresse IP publique>   # vidéo auto-hébergée (secrets générés)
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
(trois exemples fictifs, sans voix, qui restent dans l'accueil et dans Talents) :

```sh
docker compose exec api python -m tools.seed_watch_demo
```

Sur un serveur qui a l'ancienne démo (huit vidéos de couleurs), la même commande les remplace par les trois
exemples. Les vidéos des vraies personnes ne sont jamais touchées.

Une démo ajoutée avant décembre 2026 avait un léger bruit de fond ; pour le remplacer par du silence :
`docker compose exec api python -m tools.seed_watch_demo --silence`.

La liste des inscrits est dans la console admin, page **Inscrits** (`/users`, rôle platform_admin).

## 2 bis. Mot de passe oublié

L'appli envoie un code à 6 chiffres par e-mail (ou par SMS pour un compte avec téléphone, une fois Twilio
branché). Brancher Gmail, sur le serveur (le mot de passe tapé ne s'affiche pas). Coller le bloc entier,
accolades comprises : sans elles, la ligne suivante serait prise pour la réponse à la question :

```sh
{
cd /opt/nafar/deploy/staging
read -rp "Adresse Gmail : " U; read -rsp "Mot de passe d'application : " P; echo
printf '\nNAFAR_SMTP_HOST=smtp.gmail.com\nNAFAR_SMTP_PORT=587\nNAFAR_SMTP_USER=%s\nNAFAR_SMTP_PASSWORD=%s\n' "$U" "$(echo "$P" | tr -d ' ')" >> .env
docker compose up -d api worker
}
```

En cas d'échec d'envoi, `docker compose logs worker | grep -i e-mail` donne la raison.

Sans e-mail ni SMS : console admin → **Inscrits** → la personne → « Code de récupération ». Le code
(24 heures, une seule fois) se donne à cette personne seulement ; dans l'appli : « Mot de passe oublié ? »
→ « J'ai déjà un code ».

## 2 ter. Page « Confidentialité et règles »

`https://app.<domaine>/#/privacy` s'ouvre sans compte : c'est l'adresse à donner à Google Play et à l'App
Store. Mettre `NAFAR_CONTACT_EMAIL=` dans `.env` (puis `docker compose up -d api`) pour y afficher une
adresse de contact publique ; vide, aucune adresse n'est montrée.

## 3. Vérifications après déploiement

- `https://api.<domaine>/health` → `"simulated": {"sms": false, "streaming": false, …}` ;
- `https://api.<domaine>/config/public` → `"captcha_required": true` ;
- connexion depuis l'appli avec un numéro +221 et un numéro +1 : la vérification anti-robot
  s'affiche, puis le SMS arrive ;
- `https://api.<domaine>/health` → `"streaming": false` (directs réels) ;
- console admin → un événement → Direct → « Paramètres de l'encodeur » : dans OBS, Paramètres → Stream →
  Service « Personnalisé », Serveur = `rtmp://<IP>:1935/rec`, Clé = la clé affichée ; lancer, puis
  regarder depuis l'appli ; `docker compose logs mediamtx` montre « is publishing to path » ;
- un récital « depuis le téléphone » : l'hôte autorise caméra et micro, les spectateurs le voient ;
- une vidéo publiée : elle passe « en vérification » (ou « privée »), sa miniature apparaît, elle se lit
  et on peut avancer dedans.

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

## 3 ter. Vidéo auto-hébergée sur un serveur dont le proxy est partagé

Sur le VPS du pilote, le Caddy qui fait le HTTPS appartient à un autre projet (conteneur
`caddy-caddy-1`, réseau Docker `web-proxy`, sites dans `/home/ubuntu/caddy/sites/`). Dans ce cas :

```sh
cd /opt/nafar && git pull && cd deploy/staging
./install-video.sh live.51-222-6-106.sslip.io 51.222.6.106 --shared-proxy
docker compose up -d --build
sed 's/^LIVE_HOST {/live.51-222-6-106.sslip.io {/' shared-proxy/nafar-live.caddy \
  > /home/ubuntu/caddy/sites/nafar-live.caddy
docker exec caddy-caddy-1 caddy reload --config /etc/caddy/Caddyfile
```

Rien n'est modifié chez l'autre projet : un fichier de site en plus (le retirer suffit à revenir en
arrière). L'API doit déjà être sur `web-proxy` sous le nom `nafar-api` (c'est le cas sur ce VPS).
Ports à ouvrir s'il y a un pare-feu : 1935/tcp (OBS), 8890/udp (SRT), 8189/udp et 8189/tcp (téléphones ; le TCP sert de secours quand le réseau bloque l'UDP).

## 3 quater. Assistant gratuit (petite IA + recherche sur le net, sur le serveur)

L'assistant de « Apprendre l'islam » répond avec une petite IA libre qui tourne sur le serveur (Ollama +
Qwen3 4B, licence Apache-2.0) et un moteur de recherche libre (SearXNG), sans clé ni paiement. Pour chaque
question, il lit les guides de l'appli et quelques pages trouvées sur le net, répond, et l'appli montre
les pages lues (sources). Les guides passent avant le net ; sans texte qui réponde, l'appli le dit et
conseille un imam ou un oustaz.

```
cd /opt/nafar/deploy/staging
printf '\nCOMPOSE_PROFILES=ai\nNAFAR_ASSISTANT_OLLAMA_URL=http://ollama:11434\nNAFAR_ASSISTANT_SEARCH_URL=http://searxng:8080\nNAFAR_SEARXNG_SECRET=%s\n' "$(openssl rand -hex 32)" >> .env
docker compose up -d
docker compose logs -f worker | grep -i assistant   # « local assistant model ready » après quelques minutes
```

Limites : 2 cœurs et 4 Go de mémoire au plus pour l'IA (10 à 40 s par réponse avec la recherche),
0,5 cœur pour la recherche. Si `COMPOSE_PROFILES` existe déjà dans `.env`, ajoutez `ai` à sa liste.

## 4. Exploitation

- **Mise à jour** : `git pull && docker compose up -d --build` (les migrations passent au démarrage de l'API).
- **Sauvegardes** : `backup.sh` chaque nuit (cron), 14 jours conservés ; copier aussi hors du serveur.
  Il sauvegarde la base ; les vidéos du volume `media` sont à copier à part
  (`docker run --rm -v nafar-staging_media:/m -v $PWD:/b alpine tar czf /b/media.tgz -C /m .`).
- **Journaux** : `docker compose logs --since 1h api worker`. Les numéros y sont masqués et les codes SMS
  ne sont jamais écrits.
- **SMS en échec** : la table `notification_outbox` garde `attempts` et `last_error` (3 essais au plus,
  sauf numéro refusé : échec immédiat).
- **Fichiers à supprimer** : une audition retirée ou un accord révoqué met ses fichiers dans
  `storage_deletions` ; ils sont effacés juste après, et le worker réessaie tant que le bucket refuse.
- **Directs** : rien n'est créé à l'avance chez MediaMTX ; une clé de diffusion est propre à un direct
  et ne sert plus dès que le direct est terminé (l'encodeur encore branché est coupé). Les
  enregistrements (volume `recordings`) sont importés comme rediffusion puis supprimés ; ceux de la
  grande scène restent `NAFAR_STREAM_RETENTION_DAYS` jours (30 par défaut).
- **Place disque** : `df -h /` et `docker system df -v`. Les vidéos publiées sont dans le volume
  `media` (720p H.264, environ 25 Mo pour 5 minutes). Sous `NAFAR_MIN_FREE_DISK_MB` libres, les
  nouveaux envois attendent (message clair dans l'appli) ; chaque membre a `NAFAR_UPLOAD_QUOTA_MB`.
- **Passer à un stockage S3 plus tard** : `NAFAR_STORAGE_BACKEND=s3` + `NAFAR_S3_*`, `docker compose up -d`,
  puis `docker compose exec worker python -m tools.migrate_storage --apply` (les fichiers pas encore
  copiés restent lus depuis le disque entre-temps).
- **Couper un fournisseur en urgence** : remettre `NAFAR_SMS_SIMULATED=true` (ou `STREAMING`) puis
  `docker compose up -d`. Hors `dev`, les codes ne sont alors plus affichés : la connexion par SMS
  s'arrête, la connexion par mot de passe continue.
- **« Tiens-moi ma leçon »** : le modèle qui écoute (23 Mo, licence Apache 2.0) est téléchargé pendant la
  construction de l'image `api` et tourne sur le processeur, sans clé ni réglage. Compter environ 200 Mo de
  mémoire en plus pour `api`. La voix n'est ni enregistrée ni envoyée ailleurs. `NAFAR_RECITE_PER_HOUR`
  règle le nombre de phrases vérifiées par personne et par heure (900 par défaut).

## 5. Limites connues du pilote

- Un seul serveur : pas de haute disponibilité (acceptable pour un pilote régional).
- OBS envoie en RTMP (sans chiffrement de transport) ou en SRT ; la clé ne sert qu'à un direct.
- Sans serveur TURN, un téléphone derrière un pare-feu d'entreprise très strict (UDP bloqué) ne
  pourra pas envoyer son direct en WebRTC : utiliser OBS dans ce cas.
- MediaMTX ne transcode pas : on regarde dans la qualité envoyée (régler OBS en 720p, 2 500 kb/s).
- Les applis mobiles de test pointent vers `https://api.<domaine>` (la version web est construite par le service `app`) :
  `flutter build apk --dart-define=API_BASE_URL=https://api.<domaine> --dart-define=TICKET_KEY_ID=<id>`.
