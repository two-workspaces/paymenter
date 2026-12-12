# Deploy and Host Paymenter on Railway

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/deploy/paymenter-server?referralCode=sLjDXb&utm_medium=integration&utm_source=button&utm_campaign=paymenter)

[Paymenter](https://github.com/Paymenter/Paymenter) is an open-source billing panel and storefront for hosting companies: a shop with categories and products, checkout, recurring invoices, credits, coupons, a client area with services and support tickets, and server extensions that create, suspend and delete the server when an order is paid, renewed or cancelled, for Pterodactyl and Convoy, Virtualizor, VirtFusion, cPanel, Plesk, DirectAdmin and Enhance. Payments go through Stripe, PayPal or Mollie. This template runs Paymenter 1.6 from the official image, pinned to a release, on a private MariaDB and Redis, with your admin account created before the shop goes public.

## About Hosting Paymenter

The stack is three services: Paymenter (nginx, PHP-FPM, the queue worker and the scheduler in one container, from the official `ghcr.io/paymenter/paymenter` image), MariaDB and Redis. Neither database has a public address.

- **Admin created before the shop opens.** Upstream leaves the first admin to a shell command. This template creates it on the first boot from `PAYMENTER_ADMIN_EMAIL` and a generated `PAYMENTER_ADMIN_PASSWORD`, before the web server starts. Paymenter has no web installer.
- **Customers can sign up; they never get admin.** It's a storefront, so registration stays open. A registered customer has no role and gets 403 on `/admin`. You can turn registration off under Settings > Other.
- **Behind Railway's edge.** Links, redirects and cookies use your https address (`APP_URL`, applied to Settings > General > App URL on every boot), and Paymenter sees each visitor's real IP for login throttling and session locks.
- **One volume.** Uploads (logos, ticket attachments, invoice PDFs), installed extensions and themes, logs and a copy of the app key live on `/data`. The bundled extensions and themes are refreshed from the image on every boot; ones you add from the marketplace stay.
- **Queue and scheduler included.** The queue worker sends mail and provisions servers; the scheduler runs the daily billing job (invoices, reminders, suspensions) inside the same container.
- **A page instead of a crash loop.** A wrong variable, a changed app key, too little memory or an unreachable database shows a page saying what to fix, and the deploy stays up.

## Common Use Cases

- Selling Pterodactyl game servers (Minecraft and others) with automatic setup on payment
- Billing VPS or web hosting through Convoy, Virtualizor, VirtFusion, cPanel, Plesk, DirectAdmin or Enhance
- A WHMCS alternative with no licence fee (it can import from WHMCS)

## Dependencies for Paymenter Hosting

- MariaDB 11.8 LTS (included, private network only)
- Redis 8 (included, private network only)

### Deployment Dependencies

- [Paymenter documentation](https://paymenter.org/docs/getting-started/introduction/)
- [Paymenter extensions marketplace](https://paymenter.org/marketplace)
- [Pterodactyl Panel template](https://railway.com/deploy/pterodactyl-server-panel)
- [Template source on GitHub](https://github.com/two-workspaces/paymenter)

### Implementation Details

**Sign in** at your Railway domain with `admin@example.com` (or the `PAYMENTER_ADMIN_EMAIL` you set) and the `PAYMENTER_ADMIN_PASSWORD` value from the Paymenter service's Variables tab, then open `/admin`. Change the email and password under Account; both variables are read on the first boot only.

**Connect a Pterodactyl panel.** In Pterodactyl, create an Application API key (Admin > Application API) with read and write access to servers, users, nodes, locations and nests. In Paymenter, go to Admin > Extensions > Servers, add Pterodactyl, and enter the panel URL (`https://panel.example.com`) and that key. Then create a product, pick the Pterodactyl server, and fill in the egg, nest, memory, disk and location: a paid order creates the user and the server on the panel. Paymenter 1.6 supports Pterodactyl 1.x and the new 2.x panels.

**Payments.** Enable Stripe, PayPal or Mollie under Admin > Extensions > Gateways. They talk to the provider over HTTPS and work on every Railway plan.

**Email.** Mail is off until you configure it under Admin > Settings > Mail. Paymenter sends over SMTP only, and Railway allows outbound SMTP on the Pro plan only; on other plans, invoices and password resets are not emailed. Customers can still see their invoices in the client area.

**Variables.**

| Variable | What it does |
| --- | --- |
| `APP_URL` | Public address. Set it to `https://your.domain` after adding a custom domain, then redeploy. |
| `APP_KEY` | Encrypts the secrets Paymenter saves (gateway keys, mail and extension passwords). Generated; never change it. The first key is also kept on the volume, and a different one shows a page explaining how to put it back. |
| `PAYMENTER_ADMIN_EMAIL`, `PAYMENTER_ADMIN_PASSWORD` | The first admin, created on the first boot only. |

**Upgrades.** Each release of this template pins a Paymenter version; redeploying on a newer one runs the migrations by itself. The panel's one-click updater is disabled here: it rewrites the code inside the container, and the next deploy would bring the old code back over a newer database.

**Lost the admin password?** Open a shell with `railway ssh` on the Paymenter service and run `php artisan app:user:password-reset admin@example.com`.

**Memory.** Measured on Railway; filled in after testing.

Paymenter's anonymous usage statistics stay on as upstream ships them; set `TELEMETRY_ENABLED=false` to turn them off.

This template is not affiliated with or endorsed by Paymenter or Pterodactyl.

## Why Deploy Paymenter on Railway?

Railway runs the shop, its database and its cache together, with private networking between them, TLS on the public domain and a volume for each store. You skip the shell setup and the server maintenance, and pay for what the shop uses.
