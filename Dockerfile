# Paymenter from its official image (Alpine, PHP 8.3 FPM + nginx + the queue worker under
# supervisord). Bump the tag to upgrade: migrations run on every boot.
FROM ghcr.io/paymenter/paymenter:v1.6.1

COPY railway/ /usr/local/share/railway/

RUN set -eux; \
  cd /usr/local/share/railway; \
  chmod 755 railway-entrypoint.sh; \
  cp nginx.conf /etc/nginx/http.d/default.conf; \
  cp php-fpm.conf /usr/local/etc/php-fpm.conf; \
  cp supervisord.conf /etc/supervisord.conf; \
  # nginx "auto" starts one worker per host CPU (dozens on Railway): wasted memory and
  # fork failures. Two are plenty behind Railway's edge.
  sed -i 's/^worker_processes auto;/worker_processes 2;/' /etc/nginx/nginx.conf; \
  grep -q '^worker_processes 2;' /etc/nginx/nginx.conf; \
  sed -i 's|^error_log /var/log/nginx/error.log warn;|error_log /dev/stderr warn;|' /etc/nginx/nginx.conf; \
  FPM_MAX_CHILDREN=4 php-fpm -t; \
  nginx -t

# Fixed for this template; the variables a deployer may change are in the Railway template.
ENV PORT=8080 \
  APP_ENV=production \
  APP_DEBUG=false \
  DB_CONNECTION=mariadb \
  CACHE_STORE=redis \
  SESSION_DRIVER=redis \
  QUEUE_CONNECTION=database \
  LOG_CHANNEL=stack \
  LOG_STACK=daily,stderr \
  LOG_LEVEL=info
EXPOSE 8080
WORKDIR /app
ENTRYPOINT ["/usr/local/share/railway/railway-entrypoint.sh"]
CMD ["supervisord", "-n", "-c", "/etc/supervisord.conf"]
