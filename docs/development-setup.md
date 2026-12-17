# Development Setup

## Prerequisites

- Flutter SDK compatible with the constraint in `mobile_app/pubspec.yaml`.
- Python 3.11 or newer for the current backend typing and dependency set.
- Android/iOS development tools only when working with physical device transports.

## Mobile

```powershell
cd mobile_app
flutter pub get
flutter analyze
flutter test
```

To let an internet-connected Android gateway upload queued SOS messages and
load the shared SOS feed, set `RELAYX_API_BASE_URL` at launch/build time to
the team's reachable HTTPS API URL ending in `/api/v1`.

Without this value, peer relays and the local SOS queue still run, but the
gateway cannot sync with or load the backend.

The mock communication port and mock network status monitor run without radios. Existing plugin-backed transport code still needs device permissions and device testing.

## Backend

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -r requirements.txt
uvicorn app.main:app --reload
```

Set `RELAYX_DATABASE_URL` to choose the SQLAlchemy database URL. The default is a local SQLite file. Run tests with `cd backend; python -m pytest`.

## Shared protocol

The v1 SOS schema is `contracts/sos-message.schema.json`, with cross-language examples in `contracts/fixtures/`. A locally confirmed SOS is mapped to a v1 envelope with a 30-minute lifetime, signed, and persisted in the app SQLite database with a backend-sync outbox record before its canonical bytes are sent through Google Nearby Connections. Incoming v1 frames from those adapters are owned by the app-scoped `InboundCoordinator`, which validates expiry and protocol fields, verifies authentication against explicitly trusted keys, and atomically deduplicates/persists accepted messages and their outbox records. Unsupported legacy-format incoming frames are rejected rather than promoted to v1. Connected peers receive accepted messages; the pending relay worker retries queued messages every 15 seconds until backend acknowledgement, expiry, or the hop limit. When `RELAYX_API_BASE_URL` is configured, the app-scoped worker uploads pending records to the API and the feed requests active backend records; without it, records remain local. Production key enrollment/distribution and revocation are not implemented, and BLE advertising is not active. Further Nearby radio behavior, including multi-hop relay, still needs physical-device testing.

## Physical-device check — 2026-12-17

Three phones completed an SOS send, acceptance, and relay flow. This confirms Nearby discovery, direct peer delivery, and multi-hop relay for the tested foreground session after correcting the discovery service ID argument. Backend synchronization to the configured Vercel API was also confirmed. The release-signed APK was installed and checked on the test phone. Background delivery remains unverified.
