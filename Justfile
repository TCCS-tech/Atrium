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
    docker compose up -d

# Stop local PostgreSQL
db-down:
    docker compose down

# Run Rails development server
server:
    mise exec -- bin/rails server --binding 0.0.0.0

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
