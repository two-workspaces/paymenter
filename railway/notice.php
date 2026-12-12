<?php
// Router for `php -S`: one page that says what to fix, HTTP 200 on every path (the
// healthcheck included), so a misconfigured deploy shows the reason instead of restarting
// in a loop. Never put secrets in RAILWAY_NOTICE: this page is public.
$reason = getenv('RAILWAY_NOTICE') ?: 'Paymenter could not start.';
header('Content-Type: text/html; charset=utf-8');
header('Cache-Control: no-store');
$r = htmlspecialchars($reason, ENT_QUOTES);
echo <<<HTML
<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Paymenter needs attention</title><style>body{font:16px/1.5 system-ui,sans-serif;max-width:40rem;margin:4rem auto;padding:0 1rem;color:#222}
code{background:#f2f2f2;padding:.1rem .3rem;border-radius:3px}</style></head><body>
<h1>Paymenter is not running</h1><p>{$r}</p>
<p>Fix it in the service's <b>Variables</b> or <b>Settings</b> tab on Railway, then redeploy. Nothing has been changed.</p>
</body></html>
HTML;
