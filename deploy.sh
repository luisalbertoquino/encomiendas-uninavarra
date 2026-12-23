#!/bin/bash
# Script de deploy para el servidor de producción.
# Uso (como webmaster, SIN sudo):  cd /var/www/encomiendas && ./deploy.sh
#
# Esquema de dueños en el servidor:
#   - Código (., .git, vendor, node_modules, public/build): webmaster.
#   - storage y bootstrap/cache: www-data (usuario con el que corre PHP).
#   - .env: webmaster:www-data 640.
# Por eso git, composer y npm corren como webmaster, y artisan (que escribe en
# storage y bootstrap/cache) corre como www-data. Nada corre como root.
# Si PHP corriera con otro usuario: APP_USER=otro ./deploy.sh

# Todo va dentro de main(): así bash lee el script completo antes de ejecutarlo
# y un `git pull` que modifique este mismo archivo no altera la ejecución en curso.
main() {
  set -Eeuo pipefail

  cd "$(dirname "$0")"

  APP_USER="${APP_USER:-www-data}"
  ME="$(id -un)"
  artisan() { sudo -u "$APP_USER" php artisan "$@"; }

  echo "== verificaciones previas =="
  if [ "$(id -u)" -eq 0 ]; then
    echo "ERROR: no ejecutes este script con sudo; córrelo como $(stat -c '%U' .) (dueño del código)."
    exit 1
  fi

  # Laravel 13 requiere PHP >= 8.3.
  if ! php -r 'exit(version_compare(PHP_VERSION, "8.3.0", ">=") ? 0 : 1);'; then
    echo "ERROR: se requiere PHP >= 8.3 (instalado: $(php -r 'echo PHP_VERSION;')). Deploy cancelado, no se cambió nada."
    exit 1
  fi

  # Todo lo que git/composer/npm van a modificar debe ser de este usuario.
  AJENO="$(find . \( -path ./storage -o -path ./bootstrap/cache -o -path ./public/storage -o -path ./.env \) -prune \
           -o ! -user "$ME" -print -quit)"
  if [ -n "$AJENO" ]; then
    echo "ERROR: hay archivos que no son de $ME (ej.: $AJENO), probablemente de un deploy anterior con sudo."
    echo "Corrige los dueños (sudo chown -h webmaster:webmaster <archivo>) y vuelve a ejecutar. No se cambió nada."
    exit 1
  fi

  if ! sudo -u "$APP_USER" test -w storage -a -w bootstrap/cache; then
    echo "ERROR: $APP_USER no puede escribir en storage/ o bootstrap/cache/. Deploy cancelado, no se cambió nada."
    exit 1
  fi

  echo "== modo mantenimiento =="
  artisan down --retry=30 || true
  # Si algo falla más adelante, el sitio sigue en mantenimiento para no servir una versión a medias.
  trap 'echo ""; echo "ERROR: el deploy falló. El sitio sigue en mantenimiento. Corrige y vuelve a ejecutar ./deploy.sh (o: sudo -u '"$APP_USER"' php artisan up)."' ERR

  echo "== git pull =="
  git pull --ff-only origin main

  echo "== limpiando caches compiladas =="
  # Se borran a mano (no con artisan) porque una caché de una versión anterior
  # puede referenciar clases que ya no existen e impedir que artisan arranque.
  sudo -u "$APP_USER" rm -f bootstrap/cache/config.php bootstrap/cache/routes-*.php bootstrap/cache/events.php \
        bootstrap/cache/packages.php bootstrap/cache/services.php

  echo "== composer install =="
  # --no-scripts: package:discover escribe en bootstrap/cache, así que se ejecuta aparte como $APP_USER.
  composer install --no-dev --no-interaction --prefer-dist --optimize-autoloader --no-scripts
  artisan package:discover --ansi

  if [ -f package.json ] && command -v npm >/dev/null 2>&1; then
    echo "== npm ci & build =="
    npm ci
    npm run build
  else
    echo "== npm no disponible en el servidor: se omite build de assets (compilar en local y subir public/build) =="
  fi

  echo "== migraciones =="
  artisan migrate --force

  echo "== cache =="
  artisan optimize:clear
  artisan config:cache
  artisan route:cache
  artisan view:cache
  # La caché de configuración contiene los valores del .env (claves, contraseña de la BD).
  sudo -u "$APP_USER" chmod 640 bootstrap/cache/config.php

  trap - ERR
  artisan up

  echo "Deploy completo. $(sudo -u "$APP_USER" php artisan --version --no-ansi)"
  exit 0
}

main "$@"
