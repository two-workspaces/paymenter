<?php
// Runs after `artisan migrate --seed` on every boot, as the web user, inside Laravel:
//  - first boot (no admin in the database): creates the admin from PAYMENTER_ADMIN_EMAIL and
//    PAYMENTER_ADMIN_PASSWORD with the seeded "admin" role, before the web server starts;
//  - every boot: App URL (Settings > General) follows APP_URL, so links, redirects, cookies
//    and passkeys use the public https address; then the settings cache is refreshed.
require '/app/vendor/autoload.php';
$app = require '/app/bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();

use App\Models\Role;
use App\Models\Setting;
use App\Models\User;
use App\Providers\SettingsProvider;
use Illuminate\Support\Facades\Config;

Config::set('audit.console', true);
$out = fn (string $s) => fwrite(STDERR, "railway: $s\n");

if (!User::whereNotNull('role_id')->exists()) {
    $email = trim((string) getenv('PAYMENTER_ADMIN_EMAIL'));
    $password = (string) getenv('PAYMENTER_ADMIN_PASSWORD');
    $role = Role::where('name', 'admin')->first();
    if (!$role) {
        $out('the seeded "admin" role is missing');
        exit(1);
    }
    if (User::where('email', $email)->exists()) {
        // Never promote an existing account: whoever registered it would become admin.
        $out("a customer account already uses $email; set PAYMENTER_ADMIN_EMAIL to another address");
        exit(1);
    }
    $user = User::create([
        'first_name' => 'Admin',
        'last_name' => 'User',
        'email' => $email,
        'password' => $password, // hashed by the model's cast
        'role_id' => $role->id,
    ]);
    $user->forceFill(['email_verified_at' => now()])->save();
    $out("created the admin $email");

    // Settings > General requires a system address; start with the admin's.
    if (!Setting::where('key', 'system_email_address')->whereNull('settingable_type')->value('value')) {
        Setting::updateOrCreate(['key' => 'system_email_address', 'settingable_type' => null], ['value' => $email]);
    }
}

$url = rtrim((string) getenv('APP_URL'), '/');
$current = Setting::where('key', 'app_url')->whereNull('settingable_type')->first();
if (!$current || $current->value !== $url) {
    Setting::updateOrCreate(['key' => 'app_url', 'settingable_type' => null], ['value' => $url]);
    $out("App URL set to $url (from APP_URL)");
}
SettingsProvider::flushCache();
