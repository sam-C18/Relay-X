# SOS Protocol v1.1

The canonical JSON shape is `contracts/sos-message.schema.json`; delivery states are `contracts/delivery-status.schema.json`. Field names on the wire are camelCase. Timestamps must include a timezone and are normalized to UTC by the API.

The shared fixture `contracts/fixtures/sos-message-v1-active.json` is the cross-language compatibility example used by Dart and backend validation. On first launch, the app generates and securely stores an Ed25519 keypair. `originId` is lowercase SHA-256 hex of the raw 32-byte public key. Each signed packet includes that public key, a random nonce, timestamps, and the SOS payload. Receivers derive the ID from the included key and verify the Ed25519 signature; no pre-shared key list or manual peer enrollment is needed. This proves control of the key and packet integrity, not a real-world identity. Reinstallation creates a new identity.

Legacy mobile messages have no trustworthy `originId` or v1 envelope metadata. A future adapter may map a locally created legacy SOS to v1 using the current installation identity. It must not infer identity for a received legacy frame from its `deviceId`; until a safe legacy migration policy exists, such a frame must not be forwarded or uploaded as an authenticated v1 message.

## Identity and duplicate detection

- `messageId` is assigned once by the origin and remains unchanged across relays, transports, and backend sync. The origin also generates a random per-message `nonce`; receivers deduplicate on message ID and `(originId, nonce)`.
- Receivers validate schema, expiry, bounds, and origin authentication before accepting an SOS.
- Claiming a message ID in a local seen-message store must be atomic across simultaneous BLE/P2P arrivals. Duplicate frames must not fan out multiple peer relays.
- The mobile seen-set is persisted in SQLite and prunes expired entries when new messages are accepted. The backend also enforces unique message IDs and origin/nonces.
- The local MessageStore is limited to deduplication metadata. The durable backend sync queue owns the persisted payload until backend acknowledgement.
- Backend ingestion is idempotent on message ID and origin/nonce; retries return a duplicate acknowledgement instead of creating another record.
- Deduplication state and relay policy are separate concerns. A seen-message store does not choose which peers receive a relay.

## Lifetime and hops

- `createdAt` is the origin creation time; `expiresAt` is the absolute validity deadline.
- `ttlSeconds` is remaining message lifetime and must never increase as a message moves through the system. Expired messages are discarded and are not relayed or listed as active.
- `hopCount` is the number of forwarding hops already taken. A forward must increment it, and no message may be forwarded when `hopCount >= hopLimit`.
- `hopLimit` is an envelope safety bound, not a routing/relay algorithm. The research-selected policy remains behind `RelayStrategy`.

## Acknowledgements and delivery status

`delivery-status.schema.json` defines two independent status vocabularies. `peerDeliveryStatus` describes link/local acceptance and peer relay (`received`, `accepted`, `duplicate`, `relay_queued`, `failed`, `expired`). `backendSyncStatus` describes backend queue/upload (`pending`, `queued`, `syncing`, `duplicate`, `delivered_to_backend`, `failed`, `expired`).

### Legacy Delivery Status Compatibility

The previous API emitted two `deliveryStatus` values: `delivered_to_backend` after persistence (HTTP 201), and `duplicate` when the `messageId` already existed (HTTP 200). Their migration mapping is:

| Previous API `deliveryStatus` | `backendSyncStatus` | `duplicate` |
|---|---|---|
| `delivered_to_backend` | `delivered_to_backend` | `false` |
| `duplicate` | `duplicate` | `true` |

The old shared Pydantic enum also listed `received`, `accepted`, `relay_queued`, `failed`, and `expired`, but the legacy API response route did not emit them. `received`, `accepted`, and `relay_queued` are peer/link states and have no backend-sync mapping. `failed` and `expired` lack a reliable backend-versus-peer context when found in an old generic status value, so they must not be mechanically converted; the producing subsystem must be known. New states `pending`, `queued`, and `syncing` have no legacy equivalent.

The API now exposes `backendSyncStatus` as its sole response status field. The legacy `deliveryStatus` field has been removed. `backendSyncStatus` represents backend synchronization only and does not prove peer delivery. The response model rejects a response if the `duplicate` boolean disagrees with whether `backendSyncStatus` is `duplicate`. Peer/link state belongs in its separate status dimension and cannot be inferred from the backend response.

No delivery status means emergency responders have received, acknowledged, or acted on the SOS. The current API supports backend-persisted and duplicate responses. Transport and mobile durable-queue acknowledgements remain interface-level work.

## Authentication extension

The v1.1 `authentication` object has `algorithm: "Ed25519"`, the base64 raw Ed25519 `publicKey`, and a base64 `signature`. The signature covers a deterministic JSON representation of `schemaVersion`, `messageId`, `originId`, `nonce`, `createdAt`, `expiresAt`, `hopLimit`, `status`, and the complete `location` object. Relays may decrement `ttlSeconds` and increment `hopCount`; those mutable fields are excluded. The signature is preserved unchanged during forwarding. Both mobile receivers and the API verify the public-key hash and signature before accepting a packet.

The implementation provides Ed25519 signing and verification, secure private-seed persistence, self-certifying origin IDs, timestamp checks, and persistent nonce replay deduplication. The ID authenticates possession of a key only; it does not establish that the sender is a person, prevent a malicious user creating many keys, or provide key revocation/recovery.
