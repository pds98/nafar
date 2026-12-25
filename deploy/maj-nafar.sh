#!/usr/bin/env bash
# Nafar • Ubuntu staging • utiliser bash, localement sur le VPS ou via ssh ... 'bash -s'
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
  printf 'services:\n' > "$dir/precedent.yml"
  for unit in api worker app; do
    cid=$(docker compose ps -q "$unit")
    test -n "$cid" || { echo "Service absent : $unit"; return 1; }
    tag="nafar-precedent-$unit:$stamp"
    docker tag "$(docker inspect --format '{{.Image}}' "$cid")" "$tag"
    printf '  %s:\n    image: %s\n' "$unit" "$tag" >> "$dir/precedent.yml"
  done
  docker compose exec -T db pg_dump -Fc -U nafar nafar > "$dir/nafar.dump"
  docker compose exec -T db pg_restore --list < "$dir/nafar.dump" > "$dir/tables"
  grep -q 'TABLE DATA' "$dir/tables"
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
      echo "Retour aux images précédentes, sans supprimer les données."
      docker compose -f compose.yml -f "$dir/precedent.yml" up -d --no-deps --no-build --wait --wait-timeout 200 api worker app || echo 'Vérifier le retour des services avec docker compose ps.'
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
  for unit in app api worker; do docker compose build "$unit"; done
  docker compose run --rm --no-deps -T api python -c 'from app.services.recite import ear; assert ear.available(), "ONNX indisponible"'
  live=1
  docker compose up -d --no-deps --no-build --wait --wait-timeout 240 api
  docker compose up -d --no-deps --no-build --wait --wait-timeout 180 worker app
  curl -fsS --max-time 45 --retry 3 https://api.51-222-6-106.sslip.io/recite/status | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d); assert d["available"] is True'
  docker compose exec -T app sh -ec 'for f in ouverture inclinaison redressement descente assise retour; do test -s "/srv/assets/assets/nafar/$f.mp4"; done; test -s /srv/assets/assets/nafar/06-chapelet.webp'
  trap - ERR
  docker compose ps api worker app
  echo "Nafar installé sur la branche locale $target. Sauvegarde : $dir"
  cd /opt/nafar
  echo "VPS OK — $(git rev-parse --short HEAD)"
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
