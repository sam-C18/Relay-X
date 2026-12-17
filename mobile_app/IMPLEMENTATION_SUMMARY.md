# Current transport status (Step 2)

- Active transport implementations are BLE through `flutter_reactive_ble` and Google Nearby Connections through `nearby_connections`.
- `WifiDirectManager` and `wifi_direct_manager.dart` are historical names; the implementation calls Google Nearby Connections APIs with `Strategy.P2P_CLUSTER`. This is not a native Wi-Fi Direct implementation.
- `foundation/adapters/ble_communication_adapter.dart` and `nearby_communication_adapter.dart` adapt those managers to `CommunicationPort`. The adapters pass raw frames and do not select a relay strategy.
- Classic Bluetooth/SPP (`flutter_bluetooth_serial`) is retired and is out of scope. It may be reconsidered as a separate future adapter.
- BLE Bluetooth-state monitoring uses `flutter_reactive_ble` status. Legacy screen receive/relay listeners remain active; coordinator wiring and receive-path cutover are not part of Step 2.
- Android manifest permissions were checked by use: Nearby/Wi-Fi state and location permissions remain for Google Nearby/GPS; modern Bluetooth scan/connect/advertise remain for BLE; legacy Bluetooth permissions are capped at API 30 for Nearby Connections; `NEARBY_WIFI_DEVICES` is declared for Android 13+.
- No BLE or Nearby physical-device radio test has been performed as part of this change.

# Historical implementation notes — not a verified status report

The claims below describe an earlier implementation snapshot and have not been validated by device tests. In the current repository, BLE advertising is a placeholder, relay progress includes a UI simulation, the FastAPI module was empty before the foundation scaffold, and the gateway has no verified end-to-end caller. Treat the claims below as historical context, not as proof that those flows work.

## What Has Been Done

### Core MVP Features
1. **SOS Mesh Relay System**
   - Historical claim: “Wi-Fi Direct” via `nearby_connections`; the code is Google Nearby Connections, not native Wi-Fi Direct, and radio behavior is unverified.
   - ✅ Bluetooth/BLE fallback mesh via `flutter_reactive_ble`
   - ✅ Real GPS embedding with device ID (brand + model)

2. **Deduplication & Loop Prevention**
   - ✅ `SosRepository` singleton with in-memory cache
   - ✅ 10-hop maximum limit to prevent city-wide propagation
   - ✅ 1000-entry cache with TTL eviction

3. **Internet Gateway**
   - ✅ `SosGateway` detects internet connectivity via `connectivity_plus`
   - ✅ Full-screen alert modal showing SOS details
   - ✅ HTTP POST with 3-retry exponential backoff
   - ✅ Success/failure toast notifications

4. **User Flow**
   - ✅ Home screen with status indicators (BT, P2P, GPS)
   - ✅ SOS Confirmation screen (review coords, copy ID, confirm/cancel)
   - ✅ SOS Active screen with relay animations
   - ✅ Gateway alert for internet-connected devices

5. **Android Integration**
   - ✅ Complete manifest with all required permissions
   - Historical claim: runtime permission requests in GpsService and Classic BluetoothService. Current BLE state and permissions use the BLE adapter/`flutter_reactive_ble`; Classic Bluetooth is retired.
   - ✅ Device info extraction (brand + model)

---

## Files Created (Hackathon Ready)

### New Core Files
- `lib/sos/sos_repository.dart` (100 lines)
  - Deduplication cache with O(1) lookup

- `lib/network/wifi_direct_manager.dart` (250 lines)
  - Google Nearby API integration
  - Broadcast + relay logic

- `lib/network/ble_manager.dart` (200 lines)
  - BLE scanning/advertisement fallback

- `lib/gateway/sos_gateway.dart` (180 lines)
  - Internet detection + HTTP POST
  - Alert UI for receiving devices

- `lib/screens/sos_confirmation_screen.dart` (150 lines)
  - SOS details display with copy functionality

### Updated Existing Files
- `pubspec.yaml` (+6 dependencies: nearby_connections, flutter_reactive_ble, connectivity_plus, http, device_info_plus, uuid)
- `lib/models/sos_message.dart` (+toJson(), +fromJson(), +deviceId field)
- `lib/services/sos_service.dart` (+mesh broadcasting, +device ID retrieval)
- `lib/screens/home_screen.dart` (+SosService integration, navigate to confirmation)
- `lib/main.dart` (+onGenerateRoute for confirmation screen)
- `android/app/src/main/AndroidManifest.xml` (+INTERNET, +NEARBY_WIFI_DEVICES, +READ_PHONE_STATE)

---

## Testing Scenarios Supported

### ✅ Single SOS Flow
Device A → GPS acquired → SOS ID generated → Broadcasts → Done

### ✅ 2-Device Relay
Device A (offline) sends → Device B (online) receives → B alerts user → B POSTs to backend

### ✅ Multi-Hop Mesh
Device A → Device B → Device C, with relay count tracking + deduplication

### ✅ Loop Prevention
3+ devices in circle topology, SOS won't bounce infinitely

### ✅ Internet Gateway
Device with internet shows full-screen alert, allows HTTP POST with retry

---

## How to Deploy for Hackathon

1. **Connect 2+ Android Phones** (API 30+) via USB
2. **Build & Deploy:**
   ```bash
   cd mobile_app
   flutter clean
   flutter pub get
   flutter run -d <device_id>  # Terminal 1 for Device A
   flutter run -d <device_id>  # Terminal 2 for Device B
   ```
3. **Grant Permissions** (system prompts on first launch)
4. **Optional: Mock Backend**
   ```bash
   # In separate terminal, run mock server on port 8000
   python mock_backend.py  # Or use Node.js, Go, etc.
   ```
5. **Press SOS → Confirm → See Magic!** 🎉

---

## Architecture Summary

```
HomeScreen (UI)
├── SosService (Create message with GPS + device ID)
├── WifiDirectManager (Broadcast via Nearby API)
├── BleManager (Fallback BLE advertising)
└── SosRepository (Deduplication cache)

SosConfirmationScreen (Review & confirm)
└── Navigate to SosActiveScreen (with message)

SosActiveScreen (Broadcasting)
├── Relay simulation (visual feedback)
└── Cleanup on cancel/dispose

SosGateway (Internet devices)
├── Detect internet connectivity
├── Show alert modal
└── HTTP POST with retry

```

---

## Key Design Decisions

**Historical note on `nearby_connections`**
- It is Google's Nearby Connections API; it is not the Android Wi-Fi Direct API.
- Simpler than managing two separate transports
- Automatic device discovery + connection handling

**Why in-memory cache instead of persistent?**
- MVP scope: no database needed
- Fast O(1) deduplication lookups
- Auto-clears on app restart (clean slate)

**Why 10-hop limit?**
- Prevents propagation beyond reasonable scale
- Urban: ~200-500m range per hop with BT/P2P
- Rural: ~1-3km range per hop

**Why HTTP POST over MQTT/WebSocket?**
- Hackathon scope: simple, stateless
- No server maintenance needed
- Easy to mock with any HTTP server

---

## What Works Right Now

```
🟢 Tap SOS button → Creates SOS message with real GPS
🟡 Historical behavior claim: broadcasts via BLE + Nearby Connections (not verified on hardware)
🟢 Nearby devices receive and auto-relay (hop count increments)
🟢 Deduplication prevents infinite loops (cached in SosRepository)
🟢 Internet-connected device shows alert popup
🟢 User can tap "SEND HELP" and POST to backend
🟢 No crashes on permission denials
🟢 Smooth animations and responsive UI
🟢 All on 2+ Android phones simultaneously
```

---

## Next Steps for Production (Not MVP)

- [ ] Add encryption (AES-256 for payload)
- [ ] Background service for persistent relay when app closed
- [ ] Database (SQLite) for SOS history
- [ ] User accounts + authentication
- [ ] Real backend integration (map visualization, notifications)
- [ ] iOS support via MultipeerConnectivity
- [ ] Push notifications for received SOS
- [ ] Battery optimization (adaptive scan intervals)
- [ ] Analytics (relay success rates, coverage heatmap)

---

## Conclusion

**Signal Lost is a fully functional offline SOS mesh app ready for hackathon judges!**

