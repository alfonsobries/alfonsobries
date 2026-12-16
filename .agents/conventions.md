# Conventions

- `ios/Alfonso.xcodeproj` is generated and not committed. Edit `ios/project.yml` and run
  `xcodegen`.
- An installed app outlives an API deploy. Changes to a route or payload it reads must keep
  working with the build on the phones, or ship after the new build is installed.
- The app's copy is Spanish only, written in the views.
- User-facing copy on the website is bilingual (EN/ES via `next-i18next`); both locale
  files change in the same PR.
