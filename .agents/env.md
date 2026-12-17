# Environment variables

`website/` and `api/` each keep their own `.env`, gitignored and never shared between
them. These values must stay in sync by hand - check the relevant `.env.example`
files when changing one:

- `SECRET_PREFIX` (`website/.env` and `api/.env`) - must match; gates the draft-preview
  URLs.
- `API_URL` (`website/.env`) and `APP_URL` (`api/.env`) - each points at the other
  service.
- `FRONT_URL` (`api/.env`) - the frontend's public URL.
- `APPLE_CLIENT_ID` (`api/.env`) - the iOS bundle identifier Apple identity tokens are
  verified against (defaults to `com.alfonsobries.app`); see `docs/apple-sign-in.md`.
- `APNS_KEY_ID` and `APNS_PRIVATE_KEY` (`api/.env`) - the Apple push key that notifies the
  phones; the private key is the `.p8` file, base64-encoded.
- `MACHINE_URL` (`api/.env`) - where the Mac with the local model is on the tailnet;
  `companion/install.sh` prints it.
