set dotenv-load

# Default recipe: list available commands
default:
    @just --list

# Install Ruby tools, gems, start Postgres, and prepare DB
setup:
    mise install
    docker compose up -d
    mise exec -- bundle install
    mise exec -- bin/rails db:prepare

# Start local PostgreSQL via Docker
db-up:
    docker compose up -d --wait

# Stop local PostgreSQL
db-down:
    docker compose down

# Run Rails development server
server:
    mise exec -- bin/rails server --binding 0.0.0.0

# Query OneRoster API (e.g. just oneroster /users limit:5 "filter:role='guardian'")
oneroster ENDPOINT *PARAMS:
    mise exec -- ruby script/oneroster.rb {{ENDPOINT}} {{PARAMS}}

# Query Blackbaud SKY API (run `just sky auth` first, then e.g. `just sky /school/v1/roles`)
sky *ARGS:
    mise exec -- ruby script/sky_api.rb {{ARGS}}

# Run full OneRoster users sync into Postgres (page-by-page)
oneroster-sync:
    mise exec -- bin/rails runner 'puts Oneroster::Sync.perform!.inspect'

# Open Rails console
console:
    mise exec -- bin/rails console

# Run pending database migrations
migrate:
    mise exec -- bin/rails db:migrate

# Seed development data
seed:
    mise exec -- bin/rails db:seed

# Reset and re-seed database
db-reset:
    mise exec -- bin/rails db:reset

# Run the full test suite
test *ARGS:
    mise exec -- bin/rails test {{ARGS}}

# Run system tests
test-system:
    mise exec -- bin/rails test:system

# Run RuboCop linter
lint:
    mise exec -- bin/rubocop

# Run Solid Queue worker locally (for testing recurring jobs)
jobs:
    mise exec -- bin/jobs

audit:
    mise exec -- bin/bundler-audit --update

# Update zxing-wasm JS imports and matching local .wasm binary (pass a version like 3.2.0 or "latest")
update-zxing VERSION="latest":
    #!/usr/bin/env bash
    set -euo pipefail
    VERSION="{{VERSION}}"
    if [ "$VERSION" = "latest" ]; then
      VERSION=$(curl -fsSL "https://cdn.jsdelivr.net/npm/zxing-wasm/package.json" | sed -n 's/.*"version":[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
      echo "Resolved latest zxing-wasm version: $VERSION"
    fi
    echo "Downloading zxing_reader.wasm ($VERSION)..."
    mkdir -p public/wasm
    TMP_WASM=$(mktemp)
    trap 'rm -f "$TMP_WASM"' EXIT
    curl -fsSL "https://cdn.jsdelivr.net/npm/zxing-wasm@${VERSION}/dist/reader/zxing_reader.wasm" -o "$TMP_WASM"
    mv "$TMP_WASM" public/wasm/zxing_reader.wasm
    sed -i '' -E "s|zxing-wasm@[0-9]+\.[0-9]+\.[0-9]+|zxing-wasm@${VERSION}|g" \
      public/workers/barcode_worker.js \
      app/javascript/controllers/barcode_scanner_controller.js
    echo "Updated zxing-wasm to ${VERSION} ($(ls -lh public/wasm/zxing_reader.wasm | awk '{print $5}'))"
