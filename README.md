<p align="center">
  <img src="docs/assets/readme/relayx-logo.jpeg" alt="RelayX — Send help, hop by hop" width="300">
</p>

<h1 align="center">RELAYX</h1>

<p align="center"><strong>Send help, hop by hop.</strong><br>Offline-first SOS messaging with nearby peer relay and an internet gateway.</p>

<p align="center">
  <a href="https://github.com/sam-C18/Relay-X/releases/tag/v1.0.0"><strong>Download RelayX for Android · v1.0.0</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/sam-C18/Relay-X">View source</a>
</p>

<p align="center">
  <a href="docs/assets/readme/relayx-logo-animation.mp4">▶ Watch the logo animation (MP4)</a>
</p>

RELAYX is an open-source emergency SOS prototype built with Flutter, FastAPI, and a shared, versioned message protocol. It is designed to store a confirmed SOS locally, pass it between nearby phones, and sync it to a backend when an internet-connected gateway is available.

> **Prototype only:** RELAYX is not an emergency service and does not contact responders. Do not rely on it for real emergencies.

## App walkthrough

| 1 · Create an SOS | 2 · Track its status |
|---|---|
| <img src="docs/assets/readme/home-screen.jpeg" alt="RELAYX home screen with SOS button" width="280"> | <img src="docs/assets/readme/sos-sent.jpeg" alt="SOS sent screen with peer and outbox status" width="280"> |

| 3 · View an incoming SOS | 4 · Configure the app |
|---|---|
| <img src="docs/assets/readme/incoming-sos.jpeg" alt="Incoming SOS feed with active alert and map" width="280"> | <img src="docs/assets/readme/settings.jpeg" alt="RELAYX settings, identity, and permissions" width="280"> |

## How it works

1. A person reviews and confirms an SOS in the mobile app.
2. The app creates a v1.1 message, signs it with an installation key, and saves it locally before peer delivery.
3. Nearby phones validate, deduplicate, and may forward accepted messages within the message lifetime and hop limit.
4. When internet is available, an open app can upload queued messages to the API. The Feed can display active backend records.

Peer delivery and backend sync are independent paths. A connection, upload acknowledgement, or delivery status does not mean emergency responders received or acted on an SOS.

## Current capabilities

- **Nearby peer relay:** Google Nearby Connections with retries for pending messages. Recent foreground send, receive, and multi-hop relay was confirmed on three phones.
- **Signed messages:** Ed25519 signatures, self-certifying origin IDs, expiry checks, per-message nonces, and persistent duplicate/replay protection.
- **Local-first queue:** Confirmed SOS messages are stored in SQLite before peer delivery; a durable outbox queues backend synchronization.
- **Gateway and feed:** The app can sync through a reachable HTTPS API while open and load active SOS records on a map.
- **Backend and contracts:** FastAPI v1 endpoints, SQLite-default persistence, JSON Schema, delivery statuses, and shared protocol fixtures.

**Known limits:** Background relay and sync are not verified. BLE advertising is not active, and Classic Bluetooth/SPP is out of scope. Peer discovery can take time and radio behavior depends on the phones and their settings.

## Download

Get the Android APK from the [RELAYX v1.0.0 GitHub release](https://github.com/sam-C18/Relay-X/releases/tag/v1.0.0). The release page contains the APK and installation details.

**APK SHA-256:** `6f4bc9f648bd8186bf99235354258c26f64a3554f5b59018429fb9e535dbf87d`

## Run locally

### Mobile app

Requires a Flutter SDK compatible with `mobile_app/pubspec.yaml`.

```powershell
cd mobile_app
flutter pub get
flutter run
```

To enable backend sync and backend Feed data, supply a reachable HTTPS API base URL ending in `/api/v1`:

```powershell
flutter run --dart-define=RELAYX_API_BASE_URL=https://your-host.example/api/v1
```

Without this setting, local storage and peer relay remain available, but backend sync and backend Feed data are unavailable. Peer radio use requires compatible physical devices and permissions; an emulator is not a substitute for device testing.

### API

Requires Python 3.11 or newer.

```powershell
cd backend
python -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -r requirements.txt
uvicorn app.main:app --reload
```

The health endpoint is `/healthz`; versioned SOS endpoints are under `/api/v1`. The default database is local SQLite. Set `RELAYX_DATABASE_URL` to configure another SQLAlchemy database URL.

## Architecture and protocol

- [System architecture](docs/architecture.md)
- [SOS protocol and acknowledgements](docs/protocol.md)
- [Mobile network interface](docs/network-interface.md)
- [API specification](docs/openapi.yaml)
- [Development setup](docs/development-setup.md)
- [Contribution guide](CONTRIBUTING.md)
- [v1.1 SOS JSON Schema](contracts/sos-message.schema.json)
- [Shared protocol fixtures](contracts/fixtures/)

## Privacy and trust

SOS messages contain sensitive location data. The app stores an installation signing key in platform secure storage. Receivers verify the included public key and signature without manually enrolling peers. This proves possession of a key and message integrity, **not a person’s identity**. Key recovery and revocation are not implemented. Use synthetic locations in development and never log raw SOS payloads.

## License

RELAYX is licensed under the [MIT License](LICENSE).
