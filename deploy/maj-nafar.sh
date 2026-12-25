#!/usr/bin/env bash
# Nafar staging : déploiement web uniquement, sans migration ni redémarrage du backend.
set -Eeuo pipefail
umask 077
nafar_install() {
  cd /opt/nafar
  exec 9>"$HOME/.nafar-stage.lock"
  flock -n 9 || { echo 'Une installation est déjà en cours.'; return 1; }
  test -f deploy/staging/.env
  if [ -n "$(git status --porcelain)" ]; then
    echo 'Modifications locales détectées. Arrêt sans écrasement.'
    git status --short
    return 1
  fi
  git fetch origin refs/heads/main:refs/remotes/origin/main
  expected=35d676bf815ab7109f7638467560690580b1b3ca
  git merge-base --is-ancestor "$expected" origin/main || { echo 'Version de main incompatible'; return 1; }
  start=$(git rev-parse origin/main)
  git merge-base --is-ancestor HEAD "$start" || { echo "Commits locaux à conserver. Arrêt."; return 1; }
  previous=$(git symbolic-ref --short -q HEAD || true)
  old=$(git rev-parse HEAD)
  stamp=$(date -u +%Y%m%dT%H%M%SZ)
  target="integration/nafar-gestes-$stamp"
  dir="$HOME/nafar-backups/$stamp"
  mkdir -p "$dir"
  echo "Sauvegardes dans $dir"
  printf '%s\n' "$old" > "$dir/revision"
  git show "$start:deploy/Nafar-Mouvements.patch" > "$dir/gestes.patch"
  echo "5ae2f898fd555317cd9561785d2e1454c47901d186c3f995ff1b36d2db68be94  $dir/gestes.patch" | sha256sum -c -
  cd deploy/staging
  docker compose config -q
  cid=$(docker compose ps -q app)
  test -n "$cid" || { echo 'Service app absent'; return 1; }
  tag="nafar-precedent-app:$stamp"
  mkdir -p "$dir/web/srv"
  docker cp "$cid:/srv/." "$dir/web/srv/"
  docker cp "$cid:/etc/caddy/Caddyfile" "$dir/web/Caddyfile"
  test -s "$dir/web/srv/index.html"
  test -s "$dir/web/srv/main.dart.js"
  test -s "$dir/web/Caddyfile"
  if ! docker tag "$(docker inspect --format '{{.Image}}' "$cid")" "$tag" 2>/dev/null; then
    echo "Image absente. Reconstruction du site précédent depuis le conteneur actif."
    printf '%s\n' 'FROM caddy:2-alpine' 'COPY Caddyfile /etc/caddy/Caddyfile' 'COPY srv/ /srv/' 'RUN chmod -R a+rX /srv && chmod a+r /etc/caddy/Caddyfile' 'EXPOSE 8080' > "$dir/web/Dockerfile"
    docker build -t "$tag" "$dir/web"
  fi
  docker run --rm --network none --entrypoint sh "$tag" -ec 'test -s /srv/main.dart.js && caddy validate --config /etc/caddy/Caddyfile'
  printf 'services:\n  app:\n    image: %s\n' "$tag" > "$dir/precedent.yml"
  restore_files=(-f compose.yml)
  if [ -f compose.override.yml ]; then restore_files+=(-f compose.override.yml); fi
  restore_files+=(-f "$dir/precedent.yml")
  cd ../..
  live=0
  localbranch=0
  nafar_restore() {
    code=$?
    trap - ERR
    set +e
    cd /opt/nafar || exit "$code"
    echo "Échec. Sauvegardes conservées dans $dir"
    if [ "$localbranch" = 1 ]; then
      if [ -n "$previous" ]; then git switch "$previous"; else git switch --detach "$old"; fi
    fi
    if [ "$live" = 1 ]; then
      cd deploy/staging || exit "$code"
      echo "Retour au site précédent, sans supprimer les données."
      docker compose "${restore_files[@]}" up -d --no-deps --no-build --wait --wait-timeout 200 app || echo 'Vérifier le retour des services avec docker compose ps.'
    fi
    exit "$code"
  }
  trap nafar_restore ERR
  umask 022
  git switch -c "$target" "$start"
  localbranch=1
  if ! git apply --reverse --check "$dir/gestes.patch" 2>/dev/null; then
    git apply --index --check "$dir/gestes.patch"
    git apply --index "$dir/gestes.patch"
    git -c user.name="Nafar staging" -c user.email="nafar@localhost" commit -m "Intégrer les gestes animés et le chapelet tactile"
  fi
  sed '/^ARG API_BASE_URL/,$d' mobile/Dockerfile.web > "$dir/tests.Dockerfile"
  echo 'RUN flutter gen-l10n && flutter analyze --no-fatal-infos && flutter test --concurrency=1 test/assisted_reading_test.dart test/gatherings_test.dart' >> "$dir/tests.Dockerfile"
  docker build -f "$dir/tests.Dockerfile" -t nafar-gestes-tests:local mobile
  cd deploy/staging
  docker compose build app
  live=1
  docker compose up -d --no-deps --no-build --wait --wait-timeout 180 app
  docker compose exec -T app sh -ec 'wget -q -T 10 -O /dev/null http://127.0.0.1:8080/index.html && test -s /srv/main.dart.js'
  docker compose exec -T app sh -ec 'for f in ouverture inclinaison redressement descente assise retour; do test -s "/srv/assets/assets/nafar/$f.mp4"; done; test -s /srv/assets/assets/nafar/06-chapelet.webp'
  trap - ERR
  docker compose ps api worker app
  curl -fsS --max-time 15 https://api.51-222-6-106.sslip.io/recite/status || echo "Vérifier la récitation séparément"
  echo
  echo "Nafar installé sur la branche locale $target. Sauvegarde : $dir"
  cd /opt/nafar
  echo "VPS OK — interface $(git rev-parse --short HEAD)"
  if [ "${1:-}" != "--sync-main" ]; then echo 'GitHub inchangé.'; return 0; fi
  case "$(git remote get-url --push origin)" in
    https://github.com/pds98/nafar|https://github.com/pds98/nafar.git|git@github.com:pds98/nafar.git|ssh://git@github.com/pds98/nafar.git) ;;
    *) echo 'GitHub non modifié : adresse de dépôt à vérifier.'; return 0 ;;
  esac
  revision=$(git rev-parse HEAD)
  if [ "$revision" != "$start" ]; then
    test "$(git rev-parse HEAD^)" = "$start"
    git diff --check "$start" HEAD
    if ! GIT_TERMINAL_PROMPT=0 git push origin "$revision:refs/heads/main"; then
      echo "VPS OK — envoi GitHub refusé ou indisponible. Branche locale conservée : $target"
      return 0
    fi
  fi
  if [ "$(git ls-remote origin refs/heads/main | cut -f1)" = "$revision" ]; then
    echo "GITHUB MAIN OK — $revision"
    if git show-ref --verify --quiet refs/heads/main && git merge-base --is-ancestor main "$revision"; then
      git switch main && git merge --ff-only "$revision"
    fi
  else
    echo "VPS OK — synchronisation distante à vérifier."
  fi
}
nafar_install "$@"
