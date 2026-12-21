# Commands

Daily commands per project. Full reference: `commands.md` at the repo root.

## website/ (Next.js)

- `pnpm dev` / `pnpm build`
- `pnpm typecheck` / `pnpm lint` / `pnpm format`

## api/ (Laravel)

- `composer test` - Pest; single test: `./vendor/bin/pest --filter=TestName`
- `composer analyse` - PHPStan/Larastan
- `composer fix` - Pint (write); `composer lint` for check-only

## ios/ (SwiftUI)

- `xcodegen` - generate the project from `project.yml`
- `xcodebuild -scheme Alfonso -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation test` -
  build and unit tests

## mac/ (SwiftUI)

- `xcodegen` - generate the project from `project.yml`
- `xcodebuild -scheme AlfonsoMac -destination 'platform=macOS,arch=arm64' test` - build and unit tests
- `scripts/install.sh` - install it on this Mac

## companion/ (Python)

- `python3 -m unittest test_companion`

## Repo root

- `pnpm lint:docs` / `pnpm format:docs` - Markdown lint/format
- `./start-api.sh [ip]` - local API, queue worker and scheduler
