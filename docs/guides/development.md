# Development Guide

## Prerequisites

- Ruby (see [`.ruby-version`](../../.ruby-version))
- [Bun](https://bun.com/) (minimum version set via `engines.bun` in [`package.json`](../../package.json))
- Docker Desktop or Docker Engine
- Docker Compose CLI
- [Caddy](https://caddyserver.com/) — terminates TLS for `https://helios.localhost` in development

## Setup

1. Install native dependencies from the [Brewfile](../../Brewfile):

   ```bash
   brew bundle
   ```

2. Install gems, NPM packages, and create the database:

   ```bash
   bin/setup
   ```

## Configuration

**Stack path** (`Rails.configuration.data_path`):

- Production: `/data` (bind-mounted from the host stack directory)
- Development: `./stack` (relative to Rails root)
- Test: `./spec/fixtures`

**Project name:** HELIOS hard-codes the Compose project name to `solectrus` (see [`Orchestration::PROJECT_NAME`](../../app/services/orchestration.rb)). On boot, [`StartupCheck#check_compose_project_name`](../../app/services/startup_check.rb) refuses to run if `compose.yaml` does not declare `name: solectrus`. The `stack/compose.yaml` checked into this repo already has that line — leave it in place. This keeps container lookups by `com.docker.compose.project` label stable regardless of the host directory name.

## Development Workflow

Start all processes (Rails + Vite + Caddy) and open the app in your default browser:

```bash
bin/dev
```

The app is served at https://helios.localhost (via Caddy reverse proxy). On the first run, Caddy will ask for your password to install its local CA certificate.

**Key difference from production:**

- Production: HELIOS runs as a container inside the stack it manages; `docker.sock` is bind-mounted in.
- Development: HELIOS runs natively on the host and talks to the local `docker.sock` directly — no container, no socket mount needed.

Both modes use the same hybrid Docker access (docker-api gem + `docker compose` CLI + events listener). Stack detection via `com.docker.compose.project=solectrus` labels works identically in both.

### README Screenshots

The three screenshots in the README are generated, not taken by hand:

```bash
HELIOS_ADMIN_PASSWORD=… bun run screenshots [url]
```

The URL is optional and defaults to the production instance. The script drives a headless Chromium through Playwright, logs in, and writes `screenshot-configuration.png`, `screenshot-services.png` and `screenshot-backup.png` into the repository root. The locale is forced to English, and the viewport is 1280x800 at scale 2. Each PNG is requantized to a 256-color palette through ImageMagick, which halves the file size. Change any of that in [`script/screenshots.mjs`](../../script/screenshots.mjs).

---

## Testing

Line coverage must stay at 100%. `bin/coverage` exits non-zero below that threshold, so the CI step fails. Write unit and request specs proportional to the complexity of the code. If a line is not reachable, delete the line instead of writing a spec for it. Integration specs use real Docker, not mocks. [`spec/support/docker_helpers.rb`](../../spec/support/docker_helpers.rb) exposes `skip_without_docker` for tests that need a running daemon.

### Run Tests

```bash
bin/rspec                                      # all Ruby specs (serial, integration excluded)
bin/rspec spec/services/compose/file_spec.rb   # single file
bin/rspec --tag integration                    # integration specs only (real Docker, slow)
bin/parallel_rspec                             # all Ruby specs, sharded across cores (integration excluded)
bin/parallel_rspec --integration               # integration specs only, sharded across cores (real Docker)
bin/coverage                                   # merged coverage report (after bin/parallel_rspec)
SKIP_INTEGRATION=1 bin/ci                      # full CI without the integration specs (~1 min)
bun run test                                   # frontend specs (Bun test runner)
bats --recursive spec/bats/                    # shell scripts
```

CI runs the suite with `parallel_tests`, sharding it across the runner's cores and balancing shards by recorded per-file runtime. Every worker prints its own summary and failures when it finishes. The totals of all workers follow at the end.

SimpleCov runs unconditionally from [`spec/spec_helper.rb`](../../spec/spec_helper.rb) and writes the coverage report to `coverage/index.html`. In parallel runs each worker only persists its result. `bin/coverage` then collates the results into one merged report and applies the 100% threshold. The threshold is set in `bin/coverage` and not in `.simplecov`, because Ruby loads `.simplecov` on every `require 'simplecov'`. A single-file `bin/rspec` run would fail on it.

The gate applies to the fast suite alone. CI runs the integration specs in a separate job, and the coverage of that job never reaches the report. Every line must therefore be covered without Docker. Integration specs prove the behavior against real containers, they are not a source of coverage. A spec that only runs with Docker also skips when the daemon is absent, so a merged number would drop for reasons that have nothing to do with the tests.

### Test Structure

`spec/` mirrors `app/`. Roughly:

- `spec/models/`, `spec/services/`, `spec/jobs/`, `spec/channels/`, `spec/lib/` — unit tests, one file per class / module
- `spec/requests/` — HTTP-level specs per controller (plus nested folders for nested controllers)
- `spec/system/` — currently only `smoke_spec.rb` (Playwright); most flows are covered at the request level
- `spec/integration/` — slow specs that drive real Docker stacks (auto-tagged `:integration` by location; run only with `bin/parallel_rspec --integration` or `--tag integration`). Among them, the backup specs guard the pinned sidecar image versions — see [ADR-0006](../adr/0006-image-versioning-strategy.md#verifying-a-bump)
- `spec/frontend/` — Bun test specs for Stimulus controllers and frontend utils
- `spec/bats/` — Bats specs for shell scripts (e.g. `spec/bats/bootstrap/` for the bootstrap installer)
- `spec/scenarios/` — whole configurations recorded end to end, each with the input HELIOS starts from and the snapshot it must produce: `setup/` (the answers of a new installation), `import/` (a foreign stack), `export/` (a `config.yaml` of an older release). Record the snapshots anew with `UPDATE_SNAPSHOTS=1 bin/rspec spec/scenarios`; see `spec/scenarios/README.md`
- `spec/support/` — RSpec helpers and shared setup

### Writing Good Tests

- Test behavior, not implementation
- One assertion per test when possible
- Use descriptive test names: `it "preserves comments when saving"`
- Use fixtures for file-based tests
- A spec writing to a fixed disk path must scope it per process with `TEST_ENV_NUMBER` (e.g. `tmp/stack#{ENV.fetch('TEST_ENV_NUMBER', nil)}`) — parallel workers share the filesystem, so an unscoped path clobbers parallel runs
- Clean up Docker resources after integration tests
- Reach for a system test only when behavior truly requires a real browser (JS-heavy flows that can't be covered by request specs)
