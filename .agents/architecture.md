# Architecture

## website/ - Next.js + TypeScript + Tailwind CSS

- Pages router (`website/pages/`) with `getStaticProps` for SSG.
- Bilingual EN/ES via `next-i18next`; translations in `website/public/locales/{en,es}/`.
- Dark mode: `next-themes` with Tailwind dark classes.
- API client: `website/lib/api.ts` fetches from the Laravel backend at build time.
- Tailwind CSS 4 (CSS-first `@import "tailwindcss"`, JS config via `@config`) with the
  typography and forms plugins; Prettier plugin sorts classes.
- SVG system: custom SVGO config adds dark-mode class variants based on layer naming.

## api/ - Laravel + PHP 8.4+

- API-only: routes in `api/routes/api.php` - articles, projects, resume, contact form,
  typo reporting.
- Admin: Laravel Nova for content management.
- Content: Spatie Translatable (multilingual), Spatie Sluggable (URLs), slug history for
  redirects.
- Resume PDF via Spatie Browsershot + Puppeteer.
- Testing: Pest with SQLite in-memory DB. Formatting: Pint, Laravel preset.

## ios/ - SwiftUI

Purpose: a private app for two people - a chat, plus small apps for the air conditioners, smart plugs,
storage boxes, expenses, savings, the children's banks, family documents, printing, translations and the home VPN.
`ios/README.md` has the layout.

- API access: `API` (`ios/App/Core/API.swift`) sends a Sanctum bearer token kept in the
  keychain. Chats, expenses, savings, the children's banks and documents update live over Reverb private channels.
- The details and scans of the family's documents are encrypted before they are stored, and scans only
  travel through the API, never through a link to the storage. `wallet:remind` tells both parents as a
  passport or a visa gets close to its expiry; a voter card only in its last three months, and
  nothing else.
- Auth: Sign in with Apple. The API exchanges the Apple identity token at
  `POST /api/auth/apple`. Only an API response that rejects the token signs someone out;
  being offline never does. Credential setup: `docs/apple-sign-in.md`.
- The Mac app has no Apple sign-in: it shows a code from `POST /api/auth/devices` and a parent
  approves it on their iPhone.
- Offline: screens open with the last data from an on-disk cache. Writes need the network
  and roll back with a message when they fail.
- Push: the API talks to Apple's push service directly (`api/app/Notifications/Apns`).
- Smart plugs: `api/app/Plugs` reaches them through Smart Life's cloud, linked by scanning a code,
  and runs their hours every minute. New plugs are added in Smart Life and show up by themselves.
- Presence: the phones report leaving and reaching the house; `api/app/Climate` decides
  what happens to the air conditioners.

## companion/ - the Mac side

A chat can also run on a Mac's local model, and the home VPN is switched through the same
Mac and the router on its network. The app talks straight to that Mac over Tailscale;
none of it goes through the API.

## Data flow

- The Laravel API serves content (articles, projects, resume) from the database.
- Next.js fetches at build time via `getStaticProps` and generates static pages.
- Draft articles are viewable via secret preview URLs (`/secret/[secret]/posts/[slug]`).
- The contact form POSTs directly to the API, which sends Telegram notifications.
