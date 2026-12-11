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

### Back ID barcode scanning

The kiosk and admin ID scanner read PDF417 locally using ZXing WASM. The scanner requests 720p at 30 fps and reads each new frame when the decoder is free. It uses the visible guide with a 25% margin on each side and checks the full frame every fifth attempt. Every attempt uses `tryHarder`. Light, motion and contrast checks provide hints independently of decoding. A successful scan submits immediately and keeps the camera live during lookup so a first visit can reuse it for front capture.

On iPhone, the scanner requests the physical rear Ultra Wide camera by exact device ID when Safari lists it with a recognizable English label. This lens supports macro focus on compatible models. Camera selection finishes before the preview starts. If Safari hides the lens, rejects the selection or playback stalls, the scanner can use the default rear camera. Check the camera label and selection in admin scan telemetry. Device IDs stay in the browser.

Use the admin ID scanner to test the device and scan telemetry to compare camera startup, reader startup, time from the first barcode-like pattern to a successful read, and the winning crop. A blank pattern time means the local check never recognized a pattern. Refresh the bundled reader, license and WASM together with `just update-zxing 3.1.8` or specify a newer version, then run `node --test test/javascript/*.test.mjs`.

### Front ID auto-capture

The sign-in page reads the back barcode locally. Returning visitors go straight to their visit. On a first visit, the scanner shows how to flip the ID and waits for confirmation before evaluating any front images. Visitors can also skip the photo from this screen. Capturing or skipping the photo focuses the mobile number field. The kiosk displays the scanned name, date of birth and visitor type as read-only details. Vendors can also enter a company. Registration uses the saved scan, and an incomplete scan prompts the visitor to try again. Retaking the photo preserves the visitor’s entries.

The kiosk and admin crop tester default to manual capture. Set `AUTO_CAPTURE_ENABLED=true` with `GEMINI_API_KEY` to enable Gemini Decisions. This is independent of the final portrait cropper. For local testing, set `AUTO_CAPTURE_ENABLED=true`, `AUTO_CAPTURE_ADAPTER=mock` and `PHOTO_CROPPER_ADAPTER=mock`. The mock evaluator accepts the first locally qualifying card.

Once the camera opens, the browser checks framing, light, motion and focus locally. When enabled, automatic checks send a cropped JPEG up to 640 pixels wide to Rails and the configured evaluator before registration. The browser keeps up to three recent candidates in memory. It attaches the selected photo (up to 1600 pixels on the long side) to the form. Manual capture stays available throughout. Automatic checks stop after 30 seconds, three consecutive failures or leaving the tab.

Run `node --test test/javascript/*.test.mjs` with Node 24 or later and `just test test/models/license_frame_evaluator_test.rb test/integration/license_frame_check_test.rb`. Use the admin crop tester with sample cards on each target tablet to check focus, tilt, glare, dim lighting and the resulting badge crop.

## Attachment Storage & Encryption

Visitor badge headshots and front driver's license photos are stored directly in PostgreSQL (`active_storage_db_files` via `active_storage_db`) instead of on a local disk, allowing stateless, zero-downtime deploys on Render with automatic Neon backups.

Every attachment is **encrypted at rest before being written to PostgreSQL** by [`ActiveStorage::Service::EncryptedDBService`](lib/active_storage/service/encrypted_db_service.rb) and [`ActiveStorageDB::Encryptor`](lib/active_storage_db/encryptor.rb).

### Cryptographic Design
- **Cipher**: **AES-256-GCM** (authenticated encryption — detects any tampering or corruption).
- **Key Derivation**: A dedicated 256-bit AES key is derived from the configured secret using **HKDF-SHA256** (`OpenSSL::KDF.hkdf`) with a fixed application salt and info string (`atrium:active_storage_db:aes-256-gcm:v1`).
- **Per-File Nonce**: Every upload generates a fresh cryptographically random **96-bit (12-byte) IV**.
- **Row-Binding (AAD)**: The Active Storage blob's `ref` key is passed as GCM Additional Authenticated Data (AAD), so an attacker with database access cannot swap encrypted image rows between visitors without triggering a decryption failure.
- **Compact Binary Envelope**: Stored directly in the PostgreSQL `bytea` column with zero Base64 overhead (33 bytes total overhead per file):
  ```text
  [5 bytes: "ATRM\x01" magic + version] [12 bytes: IV] [16 bytes: GCM auth tag] [ciphertext...]
  ```
- **Fail-Closed Decryption**: Unencrypted or corrupted payloads raise `ActiveStorageDB::Encryptor::DecryptionError` rather than falling back to plaintext.

### Key Management & Render Setup
- The data-encryption keys live inside **`config/credentials.yml.enc`**, which is itself encrypted by your **Rails master key** (`config/master.key` locally, `RAILS_MASTER_KEY` in production):
  ```yaml
  active_storage_db:
    primary_key: "<64-char hex key>"
    previous_keys: []
  ```
- **Production (Render)**: Set `RAILS_MASTER_KEY` in your Render Web Service environment variables to the contents of `config/master.key`.
- **Optional ENV Override**: If you prefer managing keys outside `config/credentials.yml.enc`, you may set `ACTIVE_STORAGE_ENCRYPTION_KEY` (and comma-separated `ACTIVE_STORAGE_PREVIOUS_ENCRYPTION_KEYS`), which take precedence over credentials.
- **Back up `RAILS_MASTER_KEY`**: Store `RAILS_MASTER_KEY` in a password manager (e.g., 1Password/Bitwarden). If it is lost, encrypted photos stored in PostgreSQL cannot be recovered.

### Rotating the Encryption Key (Zero Downtime)
Because `ActiveStorageDB::Encryptor` always encrypts with `primary_key` and tries `[primary_key, *previous_keys]` on decrypt, you can rotate keys without downtime:

1. Generate a new 32-byte key:
   ```bash
   bin/rails active_storage_db:generate_key
   ```
2. Open credentials (`EDITOR="code --wait" bin/rails credentials:edit`), move the current `primary_key` into `previous_keys`, and paste the new key as `primary_key`:
   ```yaml
   active_storage_db:
     primary_key: "<new-64-char-hex-key>"
     previous_keys:
       - "<old-64-char-hex-key>"
   ```
3. Commit `config/credentials.yml.enc` and deploy. New uploads immediately use the new key while existing attachments continue decrypting via `previous_keys`.
4. Re-encrypt all existing rows in PostgreSQL under the new primary key (idempotent):
   ```bash
   bin/rails active_storage_db:rotate_key
   ```
5. Once `rotate_key` completes, remove the old key from `previous_keys` in `config/credentials.yml.enc` and deploy.

### Browser Caching & Privacy (`private, immutable`)
- Atrium serves attachments through Rails' Active Storage **proxy route** (`config.active_storage.resolve_model_to_route = :rails_storage_proxy`), avoiding redirect round-trips and repeated database reads.
- [`config/initializers/active_storage_encryption.rb`](config/initializers/active_storage_encryption.rb) forces proxy responses to emit **`Cache-Control: max-age=3155695200, private, immutable`**:
  - Each visitor's photo is fetched and decrypted **once per browser**, eliminating repeat DB hits on Dashboard refreshes.
  - Because `private` is set (instead of `public`), shared/intermediate proxies and CDNs are instructed **never** to cache decrypted visitor or driver's license images.
  - Uploading a new photo creates a new blob with a new signed URL, so cache invalidation is automatic.

## Commands

```bash
just test      # Run Minitest suite
just lint      # Run RuboCop
just db-up     # Start Docker Postgres
just db-down   # Stop Docker Postgres
just jobs      # Run Solid Queue worker
```
