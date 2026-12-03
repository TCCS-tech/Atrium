# Atrium — Tri-City Christian School Visitor Management

Mobile- and tablet-first visitor management system built with **Rails 8**, **Propshaft**, **importmaps**, **Hotwire** (Turbo Streams & Stimulus, no build step), **Bootstrap 5**, and **PostgreSQL** (Docker locally, Neon in production).

## Quick Start

```bash
# Install Ruby via Mise, start Postgres via Docker, install gems, and prepare DB
just setup

# Seed sample Admin, Kiosk, Visitor, and Blacklist data
just seed

# Start the Rails server
just server
```

Visit `http://localhost:3000`. In development, quick sign-in buttons are provided for both **Front Desk Admin** (`admin@tccs.org`) and **Lobby Kiosk** (`kiosk@tccs.org`).

## Key Features

- **USA Pacific Timezone Storage**: All timestamps are stored and displayed in `America/Los_Angeles` (`config.active_record.default_timezone = :local` + Postgres `timezone = 'America/Los_Angeles'`).
- **Google SSO & Roles**: Restricted to `@tccs.org` (configurable via `ALLOWED_GOOGLE_DOMAIN`). `admin` accesses Admin & Kiosk; `user` accesses Kiosk only.
- **Tablet ID Scanning**: No-build PDF417 barcode scanner (`barcode_scanner_controller.js`) with AAMVA parser + manual fallback. Returning visitors check in with a single scan; first-time visitors capture their front ID photo for automated face cropping (`LicensePhotoCropper`).
- **Real-Time Screening & Override**: Checks local `BlacklistEntry` records and `SexOffenderRegistry`. Flagged visitors trigger a full-screen red alert with audible tone on the kiosk and a live Turbo Stream alert card on the Admin desktop, where staff can **Override & Allow** or **Deny**.
- **Brother Badge Printing**: Dedicated 62mm × 100mm thermal badge print view (`/visits/:id/badge`) ready for Brother QL USB or iPad AirPrint, plus optional silent printing via `PrintNode`.
- **On-Campus View, Mass SMS & Auto-Checkout**: Live on-campus roster, mass SMS broadcast (`SmsGateway` via Twilio or mock), force sign-out, and daily 6:00 PM Pacific `AutoCheckoutJob` via Solid Queue (`config/recurring.yml`).

## Environment Variables

Copy `.env.example` to `.env` and fill in any live provider keys (`GOOGLE_CLIENT_ID`, `OFFENDERS_IO_API_KEY`, `GEMINI_API_KEY`/`OPENAI_API_KEY`, `TWILIO_*`, `PRINTNODE_*`, `DATABASE_URL`). All external adapters default to safe local `:mock` / `:browser` modes when keys are unset.

## Commands

```bash
just test      # Run Minitest suite
just lint      # Run RuboCop
just db-up     # Start Docker Postgres
just db-down   # Stop Docker Postgres
just jobs      # Run Solid Queue worker
```
