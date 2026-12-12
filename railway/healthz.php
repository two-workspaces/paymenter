<?php
// Railway's healthcheck (plain http, no X-Forwarded-Proto): answered by PHP-FPM, so a
// green deploy means nginx and PHP are both serving.
header('Content-Type: text/plain');
header('Cache-Control: no-store');
echo "ok\n";
