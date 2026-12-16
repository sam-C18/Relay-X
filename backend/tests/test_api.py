from datetime import datetime, timedelta, timezone
import base64
import hashlib
import json

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.pool import StaticPool

from app.db.base import Base
from app.main import create_app


@pytest.fixture()
def client():
    # Keep one in-memory SQLite connection available across TestClient threads.
    test_engine = create_engine(
        "sqlite://",
        connect_args={"check_same_thread": False},
        poolclass=StaticPool,
    )
    Base.metadata.create_all(bind=test_engine)
    app = create_app(database_engine=test_engine)
    with TestClient(app) as test_client:
        yield test_client
    test_engine.dispose()


def sample_message(message_id="sos-test-1"):
    now = datetime.now(timezone.utc).replace(microsecond=0)
    message = {
        "schemaVersion": "1.1",
        "messageId": message_id,
        "originId": "",
        "nonce": f"nonce-{message_id}",
        "createdAt": now.isoformat(timespec="milliseconds").replace("+00:00", "Z"),
        "expiresAt": (now + timedelta(minutes=10)).isoformat(timespec="milliseconds").replace("+00:00", "Z"),
        "ttlSeconds": 600,
        "hopCount": 0,
        "hopLimit": 8,
        "status": "active",
        "location": {"latitude": 12.9, "longitude": 77.6, "accuracyMeters": 12.0, "altitudeMeters": None},
    }
    return sign_message(message)


def sign_message(message):
    private_key = Ed25519PrivateKey.from_private_bytes(bytes(32))
    public_key = private_key.public_key().public_bytes(
        encoding=serialization.Encoding.Raw,
        format=serialization.PublicFormat.Raw,
    )
    message["originId"] = hashlib.sha256(public_key).hexdigest()
    canonical = {
        "schemaVersion": message["schemaVersion"],
        "messageId": message["messageId"],
        "originId": message["originId"],
        "nonce": message["nonce"],
        "createdAt": datetime.fromisoformat(message["createdAt"].replace("Z", "+00:00")).astimezone(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z"),
        "expiresAt": datetime.fromisoformat(message["expiresAt"].replace("Z", "+00:00")).astimezone(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z"),
        "hopLimit": message["hopLimit"],
        "status": message["status"],
        "location": message["location"],
    }
    signature = private_key.sign(
        json.dumps(canonical, separators=(",", ":"), ensure_ascii=False).encode()
    )
    message["authentication"] = {
        "algorithm": "Ed25519",
        "publicKey": base64.b64encode(public_key).decode(),
        "signature": base64.b64encode(signature).decode(),
    }
    return message


def test_health_check(client):
    response = client.get("/healthz")
    assert response.status_code == 200
    assert response.json()["status"] == "ok"


def test_sos_submit_deduplicates_and_lists(client):
    message = sample_message()
    response = client.post("/api/v1/sos", json=message)
    assert response.status_code == 201
    assert response.json()["backendSyncStatus"] == "delivered_to_backend"
    assert "deliveryStatus" not in response.json()

    duplicate = client.post("/api/v1/sos", json=message)
    assert duplicate.status_code == 200
    assert duplicate.json()["backendSyncStatus"] == "duplicate"
    assert "deliveryStatus" not in duplicate.json()
    assert duplicate.json()["duplicate"] is True

    listing = client.get("/api/v1/sos")
    assert listing.status_code == 200
    assert len(listing.json()) == 1
    assert listing.json()[0]["messageId"] == message["messageId"]


def test_sos_rejects_invalid_coordinates(client):
    message = sample_message()
    message["location"]["latitude"] = 95
    response = client.post("/api/v1/sos", json=message)
    assert response.status_code == 422


def test_sos_rejects_expired_message(client):
    message = sample_message()
    message["createdAt"] = (datetime.now(timezone.utc) - timedelta(minutes=20)).isoformat()
    message["expiresAt"] = (datetime.now(timezone.utc) - timedelta(minutes=10)).isoformat()
    message = sign_message(message)
    response = client.post("/api/v1/sos", json=message)
    assert response.status_code == 410
