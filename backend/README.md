# TelStorage CORS Proxy

A small Cloudflare Worker that proxies Telegram file downloads for the web build of TelStorage.

## Why this proxy?

Web browsers block direct downloads from Telegram's file API because of CORS restrictions. This worker validates that the requested target is a Telegram file URL, fetches it, and returns the response with CORS headers.

- Only `https://api.telegram.org/file/` URLs are accepted.
- Only `GET` and `OPTIONS` requests are handled.
- Requests without a valid `url` query parameter are rejected.

## Setup

1. Install the Cloudflare CLI:

   ```bash
   npm install -g wrangler
   ```

2. Log in to Cloudflare (the free tier is sufficient):

   ```bash
   wrangler login
   ```

3. Deploy from this directory:

   ```bash
   cd backend
   wrangler deploy
   ```

   Wrangler prints a URL such as:

   ```text
   https://telstorage-proxy.YOUR-SUBDOMAIN.workers.dev
   ```

4. Add that URL to `WORKER_URL` in the repository root `.env` file:

   ```dotenv
   WORKER_URL=https://telstorage-proxy.YOUR-SUBDOMAIN.workers.dev
   ```

   Do not edit Dart source files; the app reads `WORKER_URL` at runtime.

5. Rebuild or restart the Flutter web app and verify downloads work without CORS errors.

## Usage

The worker accepts `GET` requests with a `url` query parameter:

```text
https://telstorage-proxy.YOUR-SUBDOMAIN.workers.dev?url=https://api.telegram.org/file/bot.../documents/file.json
```

See [`SETUP.md`](SETUP.md) for a step-by-step walkthrough and troubleshooting tips.

## Cost

Cloudflare Workers' free tier includes 100,000 requests per day, which is more than enough for personal use.
