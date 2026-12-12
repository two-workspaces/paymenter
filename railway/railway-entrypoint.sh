#!/bin/sh
# Railway wrapper for ghcr.io/paymenter/paymenter. It replaces the image's own entrypoint
# (.github/docker/entrypoint.sh), doing the same steps in the same order, plus:
#   - one volume at /data for storage/, extensions/, themes/ and a copy of APP_KEY
#     (upstream mounts four folders and a .env file);
#   - variables, MariaDB and Redis checked first: a problem becomes a page saying what to
#     fix (HTTP 200, so the deploy stays up) instead of a crash loop;
#   - the first admin created from variables before the web server starts (upstream
#     leaves that to `php artisan app:user:create` in a shell);
#   - App URL synced from APP_URL on every boot;
#   - artisan run as nginx, not root (root-owned log files break the web workers).
# Compare with upstream's entrypoint at every upgrade.
set -u
HERE=/usr/local/share/railway
cd /app

log() { echo "railway: $*" >&2; }

notice() {
	log "$1"
	export RAILWAY_NOTICE="$1"
	exec su-exec nginx:nginx php -S "0.0.0.0:${PORT:-8080}" "$HERE/notice.php"
}

as_nginx() { su-exec nginx:nginx "$@"; }

# --- memory ----------------------------------------------------------------------------
# PHP-FPM workers, the queue worker, nginx and the first boot's migrations; under this
# the migrations or the admin pages get OOM-killed.
MIN_MB=${MEMORY_MIN_MB:-300}
mem_max=max
[ -r /sys/fs/cgroup/memory.max ] && mem_max=$(cat /sys/fs/cgroup/memory.max)
if [ "$mem_max" != max ] && [ "$mem_max" -lt $((MIN_MB * 1000 * 1000)) ]; then
	notice "This service has $((mem_max / 1024 / 1024)) MB of memory; Paymenter needs at least $MIN_MB MB. Raise it in the service's Settings > Resources."
fi

# --- variables -------------------------------------------------------------------------
[ "${PORT:-8080}" = 8080 ] || notice "PORT must be 8080 (nginx in this template listens there); got \"${PORT}\". Restore it from the template."

if [ -z "${APP_URL:-}" ] && [ -n "${RAILWAY_PUBLIC_DOMAIN:-}" ]; then
	APP_URL="https://${RAILWAY_PUBLIC_DOMAIN}"
fi
APP_URL="${APP_URL%/}"
case "${APP_URL:-}" in
	http://?*|https://?*) ;;
	*) notice "APP_URL must be the shop's public address, like https://\${{RAILWAY_PUBLIC_DOMAIN}} (got \"${APP_URL:-}\"). If it is empty, generate a domain under Settings > Networking first, then redeploy." ;;
esac
case "${APP_URL#*://}" in
	*/*|*" "*|*"'"*|*'"'*) notice "APP_URL must be a bare address like https://shop.example.com, with no path, spaces or quotes (got \"$APP_URL\")." ;;
esac
export APP_URL
# Cookies only over https when the shop is served over https (Railway's domains are).
case "$APP_URL" in https://*) export SESSION_SECURE_COOKIE="${SESSION_SECURE_COOKIE:-true}" ;; esac

for v in DB_HOST DB_DATABASE DB_USERNAME DB_PASSWORD; do
	eval "val=\${$v:-}"
	[ -n "$val" ] || notice "$v is empty. It is wired to the MariaDB service; restore it from the template (\${{MariaDB.…}})."
done
[ -n "${REDIS_HOST:-}" ] || notice "REDIS_HOST is empty. Restore it from the template (\${{Redis.RAILWAY_PRIVATE_DOMAIN}})."

# --- volume ----------------------------------------------------------------------------
DATA=/data
grep -q " $DATA " /proc/mounts \
	|| notice "No volume is mounted at $DATA. Paymenter keeps uploads, extensions, themes and its key there; add a volume at $DATA to this service (Settings > Volumes), then redeploy."

# APP_KEY encrypts saved secrets (payment gateway keys, mail and extension passwords). The
# first key is kept on the volume; a different one later would make those unreadable.
key="${APP_KEY:-}"
if [ -f "$DATA/app-key" ]; then
	saved=$(cat "$DATA/app-key")
	if [ -z "$key" ]; then
		key=$saved
		log "APP_KEY is empty; using the key saved on the volume."
	elif [ "$key" != "$saved" ]; then
		notice "APP_KEY is not the key this shop was set up with, so the secrets it saved (gateway keys, mail and extension passwords) can't be read with it. Put the original back: it is saved on the volume (railway ssh, then cat /data/app-key). To keep the new key instead, delete /data/app-key and redeploy, then enter those secrets again."
	fi
fi
if [ -z "$key" ]; then
	key=$(head -c 32 /dev/urandom | base64 | tr -d '\n')
	key="base64:$key"
	log "APP_KEY is empty; generated one and saved it on the volume."
fi
php -r '$k=$argv[1]; if (str_starts_with($k,"base64:")) $k=base64_decode(substr($k,7),true); exit(is_string($k)&&strlen($k)===32?0:1);' "$key" \
	|| notice "APP_KEY must be 32 characters, or base64: followed by 32 bytes in base64. The template generates one; restore it (if you never changed it, the original is saved on the volume: railway ssh, then cat /data/app-key)."
export APP_KEY="$key"

# --- MariaDB and Redis -----------------------------------------------------------------
wait_s=${DB_WAIT_SEC:-180}
out=$(php "$HERE/check.php" "$wait_s"); rc=$?
if [ "$rc" = 2 ]; then
	notice "$out"
elif [ "$rc" != 0 ]; then
	# Serve the reason, keep trying, and start Paymenter as soon as both answer.
	log "$out Retrying every 15 s."
	RAILWAY_NOTICE="$out This page retries every 15 s and starts Paymenter by itself when they answer." \
		su-exec nginx:nginx php -S "0.0.0.0:${PORT:-8080}" "$HERE/notice.php" &
	srv=$!
	trap 'kill $srv 2>/dev/null; exit 0' TERM INT
	while :; do
		sleep 15 & wait $!
		out=$(php "$HERE/check.php" 5); rc=$?
		[ "$rc" = 0 ] && break
		[ "$rc" = 2 ] && { kill "$srv"; wait "$srv" 2>/dev/null; notice "$out"; }
	done
	kill "$srv"; wait "$srv" 2>/dev/null
	trap - TERM INT
	log "MariaDB and Redis answer now, starting."
fi
# check.php prints "admin=0" when the database has no admin yet (a fresh install).
if [ "$out" = admin=0 ]; then
	e="${PAYMENTER_ADMIN_EMAIL:-}"; p="${PAYMENTER_ADMIN_PASSWORD:-}"
	echo "$e" | grep -Eq '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' \
		|| notice "PAYMENTER_ADMIN_EMAIL must be an email address; it is the admin's login (got \"$e\")."
	[ "${#p}" -ge 12 ] \
		|| notice "PAYMENTER_ADMIN_PASSWORD must be at least 12 characters. The template generates one; it is used for the first admin only."
	log "no admin in the database yet: installing, admin $e"
fi

# --- files on the volume ---------------------------------------------------------------
# storage/ (uploads, ticket attachments, invoice PDFs, OAuth keys, logs), extensions/ and
# themes/ live on the volume; the image's copies are only the starting point.
first_volume=false
[ -d "$DATA/storage" ] || first_volume=true
if $first_volume; then
	log "empty volume: copying storage, extensions and themes"
	cp -a /app/storage "$DATA/storage"
fi
mkdir -p "$DATA/storage/app/public" "$DATA/storage/framework/cache/data" "$DATA/storage/framework/sessions" \
	"$DATA/storage/framework/views" "$DATA/storage/logs" "$DATA/extensions" "$DATA/themes"
[ -f "$DATA/app-key" ] || { printf '%s' "$APP_KEY" > "$DATA/app-key"; chmod 600 "$DATA/app-key"; }
for d in storage extensions themes; do
	if [ ! -L "/app/$d" ]; then rm -rf "/app/$d"; ln -s "$DATA/$d" "/app/$d"; fi
done
# Compiled views from the previous image would outlive an upgrade on the volume.
rm -rf "$DATA/storage/framework/views/"* "$DATA/storage/framework/cache/data/"*
[ -L /app/public/storage ] || { rm -rf /app/public/storage; ln -s /app/storage/app/public /app/public/storage; }

# Bundled themes and extensions are renewed from the image on every boot (upstream does
# the same unless PAYMENTER_SKIP_DEFAULT=true); ones you add from the marketplace stay.
if [ "${PAYMENTER_SKIP_DEFAULT:-false}" != true ]; then
	for item in /app/themes_default/*; do
		[ -e "$item" ] || continue
		rm -rf "$DATA/themes/$(basename "$item")"; cp -a "$item" "$DATA/themes/"
	done
	for cat in /app/extensions_default/*; do
		[ -d "$cat" ] || continue
		c=$(basename "$cat")
		if [ ! -d "$DATA/extensions/$c" ]; then cp -a "$cat" "$DATA/extensions/"; continue; fi
		for ext in "$cat"/*; do
			[ -d "$ext" ] || continue
			rm -rf "$DATA/extensions/$c/$(basename "$ext")"; cp -a "$ext" "$DATA/extensions/$c/"
		done
	done
fi
chown -R nginx:nginx "$DATA/storage" "$DATA/extensions" "$DATA/themes"
chmod -R u+rwX,g+rX "$DATA/extensions" "$DATA/themes"

# --- PHP-FPM pool size -----------------------------------------------------------------
# Upstream allows 9 workers; each can reach ~60 MB on the admin pages, more than a 512 MB
# service holds next to the queue worker.
mc=9
if [ "$mem_max" != max ]; then
	mc=$(( (mem_max / 1048576 - 200) / 50 ))
	[ "$mc" -lt 2 ] && mc=2; [ "$mc" -gt 9 ] && mc=9
fi
export FPM_MAX_CHILDREN="${FPM_MAX_CHILDREN:-$mc}"

# --- database --------------------------------------------------------------------------
log "migrating the database"
if ! as_nginx php artisan migrate --seed --force --no-interaction; then
	notice "The database migration failed; the reason is in this service's deploy log. Nothing was started. Redeploy to try again."
fi
if ! as_nginx php "$HERE/setup.php"; then
	notice "Setting up the admin and the shop's address failed; the reason is in this service's deploy log. Redeploy to try again."
fi

# --- watch for out-of-memory kills -----------------------------------------------------
# A killed PHP worker shows up only as a 502 in the browser; say so in the deploy log.
if [ -r /sys/fs/cgroup/memory.events ]; then
	(
		seen=$(awk '$1=="oom_kill"{print $2}' /sys/fs/cgroup/memory.events)
		while sleep 30; do
			n=$(awk '$1=="oom_kill"{print $2}' /sys/fs/cgroup/memory.events)
			if [ "${n:-0}" -gt "${seen:-0}" ]; then
				log "out of memory: the kernel killed $((n - seen)) process(es) (total $n). Give the Paymenter service more memory in Settings > Resources."
				seen=$n
			fi
		done
	) &
fi

log "starting Paymenter at $APP_URL (PHP-FPM max_children $FPM_MAX_CHILDREN)"
exec "$@"
