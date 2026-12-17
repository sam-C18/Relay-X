# Contributing to RELAYX

## Ownership model

| Developer | Primary ownership | Integration boundary |
|---|---|---|
| A — Mobile application | Flutter UI, SOS use cases, app lifecycle, dependency composition | Depends on contracts; owns no transport-specific policy |
| B — Connectivity and research | CommunicationPort adapters, platform permissions, identity/security integration, relay-strategy experiments | Implements interfaces; relay algorithms remain replaceable and require research review |
| C — Backend and protocol | Shared SOS schema, OpenAPI, FastAPI, persistence, API contract tests | Coordinates schema changes with A before merge |

Ownership identifies a first responder, not a silo. Each cross-boundary change needs review from the owners of the affected contracts. Rotate incident and release coordination as a team.

## Branching and integration

- Keep `main` releasable. Use short-lived branches named `feature/<initial>/<scope>` or `fix/<initial>/<scope>`.
- Open small pull requests against `main`; require one review from another module owner and passing checks.
- Do not maintain a long-lived integration branch. Integrate continuously behind interfaces and feature flags/configuration where needed.
- Protocol changes include schema examples, compatibility notes, backend validation, and mobile impact in the same pull request or a coordinated series.
- Never commit secrets, real emergency locations, production identifiers, or generated build output.
- Keep relay experiments behind `RelayStrategy`; do not couple a research result to a transport or UI module.

## Interface ownership and change process

- Mobile contracts live in `mobile_app/lib/foundation/contracts/`.
- The cross-application wire format lives in `contracts/` and is described by `docs/openapi.yaml`.
- Backend persistence details remain private to `backend/app/db/`.
- Before changing a public interface, update its specification and add a focused contract test. Notify impacted owners in the pull request.

## Testing expectations

- Dart changes: `cd mobile_app; flutter analyze; flutter test`.
- Backend changes: `python -m pip install -r requirements.txt`, then `cd backend; python -m pytest`.
- Transport changes: unit-test lifecycle and frame encoding with fakes, then test on supported physical devices and record OS/device constraints.
- Security changes: test rejection of malformed, expired, duplicate, and unauthenticated messages. Never use real personal location data in fixtures.

## Pull request checklist

- The change stays within its module boundary or explains the cross-module contract update.
- Existing behavior is preserved or migration compatibility is documented.
- Relay policy remains replaceable; no default algorithm is smuggled into transport code.
- Tests and documentation reflect actual behavior, not intended behavior.
- Logs and screenshots contain no sensitive SOS payloads.
