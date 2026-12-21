# Commands

Command reference for the monorepo. Independent projects, each with its own
package manager state, plus repo-wide documentation tooling.

- **`website/`** — Next.js frontend (pnpm)
- **`api/`** — Laravel API backend (composer + pnpm for build tooling)
- **`ios/`** — SwiftUI app for iPhone and Apple Watch (Xcode, XcodeGen)
- **`mac/`** — menu bar app for the Mac (SwiftUI, XcodeGen)
- **`companion/`** — lets the app reach a Mac's local model (Python, no dependencies)

Run each project's commands from inside its directory unless noted otherwise.

## Quality gates

Every project exposes the same check surface. CI runs exactly these, path-gated to
the project that changed. Run them locally before pushing, in this order:
**formatter → linter → static analysis → tests**.

| Check           | website             | api                                   | ios                 | companion             |
| --------------- | ------------------- | ------------------------------------- | ------------------- | --------------------- |
| Format (write)  | `pnpm format`       | `./vendor/bin/pint`                   | —                   | —                     |
| Format (check)  | `pnpm format:check` | `./vendor/bin/pint --test`            | —                   | —                     |
| Lint            | `pnpm lint`         | —                                     | —                   | —                     |
| Typecheck       | `pnpm typecheck`    | —                                     | —                   | —                     |
| Static analysis | —                   | `composer analyse` (PHPStan/Larastan) | —                   | —                     |
| Tests           | —                   | `composer test` (Pest)                | `xcodebuild … test` | `python3 -m unittest` |

## website (`website/`)

- `pnpm dev` — Next.js dev server
- `pnpm build` — production build (generates the sitemap via `postbuild`)
- `pnpm start` — serve the production build
- `pnpm typecheck` — TypeScript (`tsc`, strict)
- `pnpm lint` — ESLint
- `pnpm format` / `pnpm format:check` — Prettier write / check
- `pnpm svg-optimize` — optimize SVGs in `public/images`

## api (`api/`)

PHP (composer):

- `composer test` — run the Pest suite (`./vendor/bin/pest`)
- `./vendor/bin/pest --filter=TestName` — run a single test
- `composer test:coverage` — tests with coverage
- `composer analyse` — PHPStan/Larastan static analysis
- `composer fix` — format with Laravel Pint (`./vendor/bin/pint`)
- `composer lint` — Pint in check-only mode (`./vendor/bin/pint --test`)
- `php artisan …` — the usual Laravel CLI

JS build tooling (pnpm — Vite/Nova components, Puppeteer for the resume PDF):

- `pnpm build` — build the Nova component assets

## ios (`ios/`)

- `xcodegen` — generate `Alfonso.xcodeproj` from `project.yml`
- `xcodebuild -scheme Alfonso -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation test`
  — build and run the unit tests
- `xcodebuild -scheme Tour …` — screenshots of every screen; needs a local API

## mac (`mac/`)

- `xcodegen` — generate `AlfonsoMac.xcodeproj` from `project.yml`
- `xcodebuild -scheme AlfonsoMac -destination 'platform=macOS,arch=arm64' test` — build and run the unit tests
- `scripts/install.sh` — build, sign and install in `/Applications` ([mac/README.md](mac/README.md))

## companion (`companion/`)

- `./install.sh` — publish this Mac's local model to the phone ([companion/README.md](companion/README.md))
- `python3 -m unittest test_companion` — tests

## Documentation (repo root)

Markdown across the repo (excluding the JS subprojects, which format their own):

- `pnpm format:docs` / `pnpm format:docs:check` — Prettier write / check
- `pnpm lint:docs` / `pnpm lint:docs:fix` — markdownlint

## Local development (repo root)

- `./start-api.sh [ip]` — serve the Laravel API; auto-detects the LAN IP (pass one
  for a physical device, or `127.0.0.1` for local only)

## CI

`.github/workflows/ci.yml` runs on pushes to `main` and on pull requests. A
`changes` job path-gates the rest: a project's job runs only when its files (or
anything under `.github/`) changed.

- **api** — Pint check → PHPStan → Pest (PHP 8.4, SQLite in-memory)
- **website** — typecheck → lint → format check
- **ios** — build → unit tests
- **mac** — build → unit tests
- **companion** — unit tests
- **docs** — markdown format check → markdownlint
