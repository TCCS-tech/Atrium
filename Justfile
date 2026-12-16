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

print-agent:
    ./print-agent/dist/atrium-print-agent --server http://localhost:3000 --location elementary --printer Brother_QL_820NWB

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

# Run Go print agent tests
print-agent-test:
    cd print-agent && mise exec -- go test -v ./...

# Build Go print agent for Windows (64-bit)
print-agent-build-windows:
    cd print-agent && GOOS=windows GOARCH=amd64 mise exec -- go build -o dist/atrium-print-agent.exe .

# Build Go print agent for current OS (macOS)
print-agent-build:
    cd print-agent && mise exec -- go build -o dist/atrium-print-agent .

# Run Solid Queue worker locally (for testing recurring jobs)
jobs:
    mise exec -- bin/jobs

audit:
    mise exec -- bin/bundler-audit --update

# Vendor the reader and its matching WASM from the same npm release.
update-zxing VERSION="latest":
    #!/usr/bin/env bash
    set -euo pipefail
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    archive=$(npm pack --loglevel=error --ignore-scripts --pack-destination "$work" "zxing-wasm@{{VERSION}}")
    tar -xzf "$work/$archive" -C "$work" package/dist/es/reader/index.js package/dist/es/share.js package/dist/reader/zxing_reader.wasm package/LICENSE package/package.json
    version=$(node -p "require('$work/package/package.json').version")
    dest="public/wasm/$version"
    mkdir -p "$dest/reader"
    cp "$work/package/dist/es/reader/index.js" "$dest/reader/"
    cp "$work/package/dist/es/share.js" "$dest/"
    cp "$work/package/dist/reader/zxing_reader.wasm" "$work/package/LICENSE" public/wasm/
    RELEASE="$version" ruby -pi -e 'sub(/ZXING_VERSION = "[^"]+"/, %Q{ZXING_VERSION = "#{ENV.fetch("RELEASE")}"})' app/javascript/barcode_decoder.js
    echo "Updated local reader from $archive"
