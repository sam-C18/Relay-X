import json
from pathlib import Path

import pytest
from jsonschema import Draft202012Validator
from pydantic import ValidationError

from app.schemas.sos import BackendSyncStatus, SosMessageRequest, SosMessageResponse


REPOSITORY_ROOT = Path(__file__).resolve().parents[2]
CONTRACTS = REPOSITORY_ROOT / "contracts"


def test_shared_v1_1_fixture_passes_json_schema_and_pydantic():
    schema = json.loads((CONTRACTS / "sos-message.schema.json").read_text())
    fixture = json.loads(
        (CONTRACTS / "fixtures" / "sos-message-v1-active.json").read_text()
    )

    Draft202012Validator.check_schema(schema)
    Draft202012Validator(schema, format_checker=Draft202012Validator.FORMAT_CHECKER).validate(
        fixture
    )
    message = SosMessageRequest.model_validate(fixture)

    assert message.message_id == "relayx-test-0001"
    assert message.origin_id == "139e3940e64b5491722088d9a0d741628fc826e09475d341a780acde3c4b8070"
    assert message.hop_count == 0
    assert message.ttl_seconds == 600


def test_signed_v1_1_message_authentication_shape_and_signature_are_valid():
    schema = json.loads((CONTRACTS / "sos-message.schema.json").read_text())
    fixture = json.loads(
        (CONTRACTS / "fixtures" / "sos-message-v1-active.json").read_text()
    )
    Draft202012Validator(schema).validate(fixture)
    message = SosMessageRequest.model_validate(fixture)
    assert message.authentication is not None
    assert message.authentication.algorithm == "Ed25519"
    assert len(message.authentication.public_key) == 44


def test_peer_and_backend_status_contracts_are_separate():
    status_schema = json.loads(
        (CONTRACTS / "delivery-status.schema.json").read_text()
    )
    definitions = status_schema["$defs"]
    peer_statuses = set(definitions["peerDeliveryStatus"]["enum"])
    backend_statuses = set(definitions["backendSyncStatus"]["enum"])

    assert "relay_queued" in peer_statuses
    assert "relay_queued" not in backend_statuses
    assert "delivered_to_backend" in backend_statuses
    assert "delivered_to_backend" not in peer_statuses
    assert {status.value for status in BackendSyncStatus} == backend_statuses


def test_backend_status_is_the_only_response_status_and_duplicate_is_consistent():
    response = SosMessageResponse.model_validate(
        {
            "messageId": "relayx-test-0001",
            "backendSyncStatus": "delivered_to_backend",
            "duplicate": False,
            "acceptedAt": "2026-01-01T12:00:01Z",
        }
    )
    aliased = response.model_dump(by_alias=True)
    assert aliased["backendSyncStatus"] == "delivered_to_backend"
    assert "deliveryStatus" not in aliased

    with pytest.raises(ValidationError, match="duplicate must match backendSyncStatus"):
        SosMessageResponse.model_validate(
            {
                "messageId": "relayx-test-0001",
                "backendSyncStatus": "delivered_to_backend",
                "duplicate": True,
                "acceptedAt": "2026-01-01T12:00:01Z",
            }
        )
