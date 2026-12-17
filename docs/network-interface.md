# Mobile Network Interface Specification

## CommunicationPort

Each transport implementation conforms to `mobile_app/lib/foundation/contracts/communication_port.dart`:

- `start()` starts discovery/advertising/receive work and reports lifecycle through `states`.
- `receivedFrames` yields a peer identifier and opaque byte payload. The transport does not parse SOS data.
- `sendToPeer(peerId, payload)` sends one frame to one connected peer.
- `broadcast(payload)` may send over the adapter's available peers; the adapter reports failures rather than implying remote delivery.
- `connectedPeerIds` is a current snapshot. `stop()` cancels resources and returns to `stopped`.
- State values are `stopped`, `starting`, `ready`, `unavailable`, and `failed`.

Do not equate discovery, connection, or local write completion with application receipt. Add explicit link acknowledgements only where the concrete transport can support and test them.

## RelayStrategy

`mobile_app/lib/foundation/contracts/relay_strategy.dart` defines an injectable policy interface. The context contains message identity, hop count/limit, expiry, ingress peer, and connected peers. The decision can request forwarding to selected peers, no forwarding, or deferral.

The runtime's `ConnectedPeersRelayStrategy` forwards accepted messages to currently connected peers except the ingress peer. `PendingPeerRelayWorker` retries locally queued messages every 15 seconds so devices can pass them to peers encountered later. Retries stop when the local gateway acknowledges the message, the 30-minute message lifetime expires, or the hop limit is reached. The strategy interface remains replaceable for future routing policies.

## Inbound coordinator

The coordinator is app-scoped, subscribes once, and owns validation, authentication, duplicate claiming, backend queue submission, strategy evaluation, and direct peer dispatch. `BackendSyncQueue.enqueue` atomically accepts a message and creates its backend-sync outbox record, returning `queued` or `duplicate`. SQLite enforces the unique `messageId` across BLE and Nearby and across restarts. Authentication failure or storage failure prevents coordinator relay. Peer delivery status remains separate from backend-sync status.

The app composition root starts the existing BLE and Google Nearby adapters through a multi-transport `CommunicationPort`. The old typed SOS listeners remain available for legacy frames; v1 frames enter the coordinator through the opaque raw-frame stream. Hardware behavior remains unverified until device tests are performed. The production trust store currently has no key-enrollment/distribution workflow, so unknown peer signatures are rejected.
