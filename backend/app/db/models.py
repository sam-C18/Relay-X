from datetime import datetime

from sqlalchemy import DateTime, Integer, JSON, String, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base


class SosRecord(Base):
    __tablename__ = "sos_messages"
    __table_args__ = (UniqueConstraint("origin_id", "nonce", name="uq_sos_origin_nonce"),)

    message_id: Mapped[str] = mapped_column(String(128), primary_key=True)
    origin_id: Mapped[str] = mapped_column(String(128), nullable=False, index=True)
    nonce: Mapped[str] = mapped_column(String(128), nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False, index=True)
    hop_count: Mapped[int] = mapped_column(Integer, nullable=False)
    hop_limit: Mapped[int] = mapped_column(Integer, nullable=False)
    status: Mapped[str] = mapped_column(String(16), nullable=False)
    payload: Mapped[dict] = mapped_column(JSON, nullable=False)
