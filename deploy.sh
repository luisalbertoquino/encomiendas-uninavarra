#!/bin/bash
# Script de deploy para el servidor de producción.
# Correr desde /var/www/encomiendas como usuario webmaster (con sudo si los permisos de archivo lo requieren).
# Uso: ./deploy.sh

# Todo va dentro de main(): así bash lee el script completo antes de ejecutarlo
# y un `git pull` que modifique este mismo archivo no altera la ejecución en curso.
main() {
  set -euo pipefail

  cd "$(dirname "$0")"

  echo "== verificando PHP =="
  # Laravel 13 requiere PHP >= 8.3: se aborta antes de tocar nada si el servidor no cumple.
  if ! php -r 'exit(version_compare(PHP_VERSION, "8.3.0", ">=") ? 0 : 1);'; then
    echo "ERROR: se requiere PHP >= 8.3 (instalado: $(php -r 'echo PHP_VERSION;')). Deploy cancelado, no se cambió nada."
    exit 1
  fi

  echo "== modo mantenimiento =="
  php artisan down --retry=30 || true
  # Si algo falla más adelante, el sitio sigue en mantenimiento para no servir una versión a medias.
  trap 'echo ""; echo "ERROR: el deploy falló. El sitio sigue en mantenimiento. Corrige y vuelve a ejecutar ./deploy.sh (o usa: php artisan up)."' ERR

  echo "== git pull =="
  git pull origin main

  echo "== limpiando caches compiladas =="
  # Se borran a mano (no con artisan) porque una caché de una versión anterior
  # puede referenciar clases que ya no existen e impedir que artisan arranque.
  rm -f bootstrap/cache/config.php bootstrap/cache/routes-*.php bootstrap/cache/events.php \
        bootstrap/cache/packages.php bootstrap/cache/services.php

  echo "== composer install =="
  composer install --optimize-autoloader --no-dev --no-interaction

  if [ -f package.json ] && command -v npm >/dev/null 2>&1; then
    echo "== npm install & build =="
    # Cache fuera de /var/www: ese directorio es inmutable (chattr +i) y bloquea crear /var/www/.npm
    npm ci --cache /tmp/npm-cache-www-data
    npm run build --cache /tmp/npm-cache-www-data
  else
    echo "== npm no disponible en el servidor: se omite build de assets (compilar en local y subir public/build) =="
  fi

  echo "== migraciones =="
  php artisan migrate --force

  echo "== cache =="
  php artisan optimize:clear
  php artisan config:cache
  php artisan route:cache
  php artisan view:cache

  trap - ERR
  php artisan up

  echo "Deploy completo. Laravel $(php artisan --version --no-ansi | awk '{print $3}')"
  exit 0
}

main "$@"
