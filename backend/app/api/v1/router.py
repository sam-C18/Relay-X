from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, Query, Response
from sqlalchemy import delete, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session
from pydantic import ValidationError

from ...core.database import get_db
from ...db.models import SosRecord
from ...schemas.sos import BackendSyncStatus, SosMessageRequest, SosMessageResponse

router = APIRouter()


def _response(message_id: str, status: BackendSyncStatus, duplicate: bool) -> SosMessageResponse:
    return SosMessageResponse(
        messageId=message_id,
        backendSyncStatus=status,
        duplicate=duplicate,
        acceptedAt=datetime.now(timezone.utc),
    )


@router.post("/sos", response_model=SosMessageResponse)
def submit_sos(
    message: SosMessageRequest,
    response: Response,
    db: Session = Depends(get_db),
) -> SosMessageResponse:
    now = datetime.now(timezone.utc)
    db.execute(delete(SosRecord).where(SosRecord.expires_at <= now))
    db.flush()

    existing = db.get(SosRecord, message.message_id)
    if existing is not None:
        response.status_code = 200
        return _response(message.message_id, BackendSyncStatus.DUPLICATE, True)

    replay = db.scalar(
        select(SosRecord).where(
            SosRecord.origin_id == message.origin_id,
            SosRecord.nonce == message.nonce,
        )
    )
    if replay is not None:
        response.status_code = 200
        return _response(message.message_id, BackendSyncStatus.DUPLICATE, True)

    if message.expires_at <= now or message.ttl_seconds <= 0:
        raise HTTPException(status_code=410, detail="SOS message has expired")

    record = SosRecord(
        message_id=message.message_id,
        origin_id=message.origin_id,
        nonce=message.nonce,
        created_at=message.created_at,
        expires_at=message.expires_at,
        hop_count=message.hop_count,
        hop_limit=message.hop_limit,
        status=message.status,
        payload=message.model_dump(by_alias=True, mode="json"),
    )
    db.add(record)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        response.status_code = 200
        return _response(message.message_id, BackendSyncStatus.DUPLICATE, True)
    response.status_code = 201
    return _response(message.message_id, BackendSyncStatus.DELIVERED_TO_BACKEND, False)


@router.get("/sos", response_model=list[SosMessageRequest])
def list_sos(
    limit: int = Query(default=100, ge=1, le=500),
    db: Session = Depends(get_db),
) -> list[SosMessageRequest]:
    now = datetime.now(timezone.utc)
    records = db.scalars(
        select(SosRecord)
        .where(SosRecord.expires_at > now, SosRecord.status == "active")
        .order_by(SosRecord.created_at.desc())
        .limit(limit)
    ).all()
    verified: list[SosMessageRequest] = []
    for record in records:
        try:
            verified.append(SosMessageRequest.model_validate(record.payload))
        except ValidationError:
            # Older unsigned records are retained for audit but never served
            # as authenticated active alerts.
            continue
    return verified
