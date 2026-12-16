import base64
import hashlib
import json
from datetime import datetime, timedelta, timezone
from enum import StrEnum
from typing import Literal

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator


class Location(BaseModel):
    model_config = ConfigDict(extra="forbid")

    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)
    accuracy_meters: float = Field(alias="accuracyMeters", ge=0)
    altitude_meters: float | None = Field(default=None, alias="altitudeMeters")


class Ed25519Authentication(BaseModel):
    model_config = ConfigDict(populate_by_name=True, extra="forbid")

    algorithm: Literal["Ed25519"]
    public_key: str = Field(alias="publicKey", min_length=44, max_length=44)
    signature: str = Field(pattern=r"^[A-Za-z0-9+/]{86}==$")


class SosMessageRequest(BaseModel):
    model_config = ConfigDict(populate_by_name=True, extra="forbid")

    schema_version: Literal["1.1"] = Field(alias="schemaVersion")
    message_id: str = Field(alias="messageId", min_length=1, max_length=128)
    origin_id: str = Field(alias="originId", pattern=r"^[0-9a-f]{64}$")
    nonce: str = Field(min_length=1, max_length=128)
    created_at: datetime = Field(alias="createdAt")
    expires_at: datetime = Field(alias="expiresAt")
    ttl_seconds: int = Field(alias="ttlSeconds", ge=0)
    hop_count: int = Field(alias="hopCount", ge=0)
    hop_limit: int = Field(alias="hopLimit", ge=0)
    status: Literal["active", "cancelled"]
    location: Location
    authentication: Ed25519Authentication

    @field_validator("created_at", "expires_at")
    @classmethod
    def timestamps_must_be_timezone_aware(cls, value: datetime) -> datetime:
        if value.tzinfo is None or value.utcoffset() is None:
            raise ValueError("timestamps must include a timezone")
        return value.astimezone(timezone.utc)

    @field_validator("expires_at")
    @classmethod
    def expiry_must_follow_creation(cls, value: datetime, info: object) -> datetime:
        created_at = info.data.get("created_at")  # type: ignore[attr-defined]
        if created_at is not None and value <= created_at:
            raise ValueError("expiresAt must be later than createdAt")
        return value

    @model_validator(mode="after")
    def hop_count_must_not_exceed_limit(self) -> "SosMessageRequest":
        if self.hop_count > self.hop_limit:
            raise ValueError("hopCount must not exceed hopLimit")
        public_key_bytes = base64.b64decode(
            self.authentication.public_key, validate=True
        )
        if len(public_key_bytes) != 32:
            raise ValueError("authentication.publicKey must be 32 bytes")
        if hashlib.sha256(public_key_bytes).hexdigest() != self.origin_id:
            raise ValueError("originId must be SHA-256 of authentication.publicKey")
        if self.created_at > datetime.now(timezone.utc) + timedelta(minutes=2):
            raise ValueError("createdAt is too far in the future")

        signed_location = {
            "latitude": self.location.latitude,
            "longitude": self.location.longitude,
            "accuracyMeters": self.location.accuracy_meters,
            "altitudeMeters": self.location.altitude_meters,
        }
        canonical = json.dumps(
            {
                "schemaVersion": "1.1",
                "messageId": self.message_id,
                "originId": self.origin_id,
                "nonce": self.nonce,
                "createdAt": self.created_at.isoformat(timespec="milliseconds").replace("+00:00", "Z"),
                "expiresAt": self.expires_at.isoformat(timespec="milliseconds").replace("+00:00", "Z"),
                "hopLimit": self.hop_limit,
                "status": self.status,
                "location": signed_location,
            },
            separators=(",", ":"),
            ensure_ascii=False,
        ).encode("utf-8")
        try:
            Ed25519PublicKey.from_public_bytes(public_key_bytes).verify(
                base64.b64decode(self.authentication.signature, validate=True),
                canonical,
            )
        except (InvalidSignature, ValueError) as error:
            raise ValueError("SOS origin signature is invalid") from error
        return self


class BackendSyncStatus(StrEnum):
    PENDING = "pending"
    QUEUED = "queued"
    SYNCING = "syncing"
    DUPLICATE = "duplicate"
    DELIVERED_TO_BACKEND = "delivered_to_backend"
    FAILED = "failed"
    EXPIRED = "expired"


class SosMessageResponse(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    message_id: str = Field(alias="messageId")
    backend_sync_status: BackendSyncStatus = Field(alias="backendSyncStatus")
    duplicate: bool
    accepted_at: datetime = Field(alias="acceptedAt")

    @model_validator(mode="after")
    def duplicate_flag_must_match_status(self) -> "SosMessageResponse":
        if self.duplicate != (self.backend_sync_status == BackendSyncStatus.DUPLICATE):
            raise ValueError("duplicate must match backendSyncStatus")
        return self


class HealthResponse(BaseModel):
    status: Literal["ok"]
    service: str = "relayx-api"
