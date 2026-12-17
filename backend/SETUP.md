# CORS Proxy Quick Setup

Web browsers cannot download directly from Telegram's file API because of CORS. TelStorage's web build sends Telegram file downloads through a Cloudflare Worker proxy.

## 1. Install Wrangler

```bash
npm install -g wrangler
```

## 2. Log in to Cloudflare

```bash
wrangler login
```

Create a free Cloudflare account if you do not have one and authorize Wrangler in the browser.

## 3. Deploy the worker

```bash
cd backend
wrangler deploy
```

Wrangler prints the deployed URL, for example:

```text
https://telstorage-proxy.YOUR-SUBDOMAIN.workers.dev
```

## 4. Configure the Flutter app

Copy the example environment file at the repository root and set `WORKER_URL`:

```bash
cp .env.example .env
```

```dotenv
SCRIPT_URL=https://script.google.com/macros/s/YOUR_APPS_SCRIPT_DEPLOYMENT_ID/exec
WORKER_URL=https://telstorage-proxy.YOUR-SUBDOMAIN.workers.dev
```

The app reads `WORKER_URL` at runtime from `lib/core/services/telegram_service.dart`; no source edits are needed.

## 5. Test

1. Run the Flutter web app: `flutter run -d chrome`.
2. Sign in and upload or open a file.
3. Confirm downloads complete without CORS errors.

## Troubleshooting

- **`wrangler: command not found`** — install Node.js and reinstall Wrangler with `npm install -g wrangler`.
- **`Failed to publish`** — check `wrangler whoami` and run `wrangler login` again.
- **Still getting CORS errors** — confirm `WORKER_URL` in `.env` matches the deployed worker URL exactly, then restart the app so `.env` reloads.
- **Requests rejected with 403** — the target URL must begin with `https://api.telegram.org/file/`.
