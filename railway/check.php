<?php
// Checks MariaDB and Redis before Paymenter starts. Usage: php check.php WAIT_SECONDS
// exit 0: both answer; prints "admin=1" if the database already has an admin, else "admin=0"
// exit 1: not reachable within WAIT_SECONDS (worth retrying); prints the reason
// exit 2: reachable but refused (a wrong variable); prints what to fix
$wait = (int) ($argv[1] ?? 180);
$deadline = time() + $wait;

$host = getenv('DB_HOST');
$port = getenv('DB_PORT') ?: '3306';
$db = getenv('DB_DATABASE');
$user = getenv('DB_USERNAME');
$pass = getenv('DB_PASSWORD');

$pdo = null;
$last = '';
while (true) {
    try {
        $pdo = new PDO("mysql:host=$host;port=$port;dbname=$db", $user, $pass, [
            PDO::ATTR_TIMEOUT => 5,
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        ]);
        break;
    } catch (PDOException $e) {
        $code = $e->errorInfo[1] ?? 0;
        $last = $e->getMessage();
        if ($code == 1045) {
            echo "MariaDB refused the login for user \"$user\": DB_USERNAME or DB_PASSWORD doesn't match the MariaDB service. Restore them from the template (\${{MariaDB.MARIADB_USER}}, \${{MariaDB.MARIADB_PASSWORD}}).";
            exit(2);
        }
        if ($code == 1044 || $code == 1049) {
            echo "MariaDB has no database \"$db\" that user \"$user\" can use. Restore DB_DATABASE from the template (\${{MariaDB.MARIADB_DATABASE}}).";
            exit(2);
        }
    }
    if (time() >= $deadline) {
        $reason = preg_replace('/^SQLSTATE\[[^]]*\]\s*(\[\d+\]\s*)?/', '', $last);
        echo "Can't reach MariaDB at $host:$port after $wait s ($reason). Check that the MariaDB service is running.";
        exit(1);
    }
    sleep(3);
}

$rhost = getenv('REDIS_HOST');
$rport = (int) (getenv('REDIS_PORT') ?: 6379);
$rpass = getenv('REDIS_PASSWORD');
while (true) {
    try {
        $r = new Redis();
        $r->connect($rhost, $rport, 3.0);
        if ($rpass !== false && $rpass !== '' && $rpass !== 'null') {
            if (!$r->auth($rpass)) {
                throw new RedisException($r->getLastError() ?: 'WRONGPASS');
            }
        }
        $r->ping();
        break;
    } catch (Throwable $e) {
        $msg = $e->getMessage();
        if (stripos($msg, 'WRONGPASS') !== false || stripos($msg, 'invalid password') !== false
            || stripos($msg, 'NOAUTH') !== false || stripos($msg, 'AUTH failed') !== false) {
            echo "Redis refused the password: REDIS_PASSWORD doesn't match the Redis service. Restore it from the template (\${{Redis.REDIS_PASSWORD}}).";
            exit(2);
        }
        $last = $msg;
    }
    if (time() >= $deadline) {
        echo "Can't reach Redis at $rhost:$rport after $wait s ($last). Check that the Redis service is running.";
        exit(1);
    }
    sleep(3);
}

$admin = 0;
try {
    $admin = (int) $pdo->query('SELECT COUNT(*) FROM users WHERE role_id IS NOT NULL')->fetchColumn() > 0 ? 1 : 0;
} catch (PDOException $e) {
    // No users table yet: a fresh database.
}
echo "admin=$admin";
exit(0);
