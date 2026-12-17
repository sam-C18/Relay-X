# RELAYX Architecture

## System boundary

The repository contains a mobile application and API. The shared protocol is the integration boundary; application modules do not import another application's implementation.

```mermaid
flowchart LR
  subgraph Mobile[Mobile application]
    UI[Presentation] --> UC[SOS use cases]
    UC --> GPS[Location provider]
    UC --> OUTBOX[Durable backend sync queue]
    T[Transport registry] --> IN[App-scoped inbound coordinator]
    IN --> AUTH[Identity and message authentication]
    IN --> SEEN[Seen-message repository]
    IN --> STRATEGY[RelayStrategy interface]
    STRATEGY --> PEER[Peer relay dispatch]
    PEER --> T
    IN --> OUTBOX
    T --> ADAPTERS[BLE / Nearby / future adapters]
  end
  T <--> PEERS[Nearby devices]
  OUTBOX --> GW[Gateway worker]
  GW --> API[Versioned FastAPI]
  API --> DB[(Database)]
  CONTRACT[Shared versioned protocol] -.-> T
  CONTRACT -.-> API
```

Peer relay and backend delivery are separate paths. The coordinator sends accepted messages to connected peers, and a periodic worker retries queued messages every 15 seconds. The gateway uploads the same durable outbox; acknowledgement removes a message from the relay queue. Both paths stop at the 30-minute expiry, while peer forwarding also respects the hop limit. Backend availability does not gate peer forwarding.

The inbound coordinator owns the app-scoped receive → authenticate → deduplicate → enqueue → relay-decision loop. Screens present state and invoke use cases; they do not own transport subscriptions.

## Mobile module boundaries

- `foundation/contracts`: communication, relay strategy, repository, network status, protocol codec, authentication, and backend queue seams.
- `foundation/application`: app-scoped inbound orchestration. Dependencies are constructor-injected.
- `foundation/testing`: deterministic fakes. No radio plugins are needed for contract tests.
- `foundation/adapters`: `NearbyCommunicationAdapter` wraps Google Nearby Connections through the legacy `WifiDirectManager` and is the active peer transport. `BleCommunicationAdapter` remains for Bluetooth state and permission checks; BLE advertising is not active and it is excluded from the relay port. Classic Bluetooth/SPP is out of scope.
- `network`, `services`, `sos`, `gateway`: preserved existing implementation areas. Adapter presence does not mean hardware behavior has been verified; BLE and Nearby radio testing on physical devices remains outstanding.

Confirmed local SOS messages cross the application mapper into v1, are signed and persisted with their backend outbox record before Nearby broadcast. The app-scoped coordinator verifies an explicitly enrolled origin key, deduplicates, stores, and forwards accepted messages to connected peers other than the sender. A foreground worker retries backend uploads against the configured HTTPS API.

## Backend boundaries

`backend/app/api/v1` owns HTTP routes, `schemas` own request/response validation, `db` owns persistence models, and `core` owns configuration and sessions. `/healthz` is unversioned operational health; application resources are under `/api/v1`.

## Dependency and security rules

- Domain contracts do not depend on Flutter plugins, FastAPI, a map SDK, or a relay strategy implementation.
- Transport adapters deliver frames; they do not decide which messages to relay.
- The default relay strategy forwards to connected peers other than the sender. A pending relay worker retries queued messages every 15 seconds until gateway acknowledgement, expiry, or the hop limit.
- SOS payloads are accepted only after Ed25519 verification against an explicitly trusted public key. Settings supports manual origin ID/public key enrollment; automated rotation and revocation are not implemented.
- Avoid logging coordinates or raw payloads. Establish retention, privacy, and operational access rules before production use.
