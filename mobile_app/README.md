# Mobile application

This Flutter app creates signed SOS messages with a 30-minute lifetime, discovers peers with Google Nearby Connections, forwards pending messages every 15 seconds until gateway acknowledgement or expiry, and uploads its durable outbox from an internet-connected gateway while the app is open.

Receivers verify Ed25519 signatures against manually enrolled origin keys. Enroll the SOS origin key on each relay/gateway device through Settings before the offline demonstration. The backend worker retries queued messages against `RELAYX_API_BASE_URL`, which must be a reachable HTTPS API ending in `/api/v1`. The Feed shows active local/backend SOS records on a map. BLE advertising is not active. Validate the flow on the actual Android phones; emulator radio behavior is not a substitute.

Run checks from this directory:

```powershell
flutter pub get
flutter analyze
flutter test
```

See the root [development setup](../docs/development-setup.md), [network interface](../docs/network-interface.md), and [architecture](../docs/architecture.md).
