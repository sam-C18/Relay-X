from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import inspect, text
from sqlalchemy.orm import sessionmaker
import json

from .api.v1.router import router as v1_router
from .core.database import engine
from .core.database import get_db
from .db.base import Base
from .db import models  # noqa: F401 - registers ORM tables with Base.metadata
from .schemas.sos import HealthResponse


def create_app(database_engine=engine) -> FastAPI:
    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        Base.metadata.create_all(bind=database_engine)
        if database_engine.dialect.name == "sqlite":
            columns = {
                column["name"]
                for column in inspect(database_engine).get_columns("sos_messages")
            }
            with database_engine.begin() as connection:
                if "nonce" not in columns:
                    connection.execute(
                        text("ALTER TABLE sos_messages ADD COLUMN nonce VARCHAR(128)")
                    )
                old_rows = connection.execute(
                    text("SELECT message_id, payload FROM sos_messages WHERE nonce IS NULL")
                ).all()
                for message_id, payload in old_rows:
                    if isinstance(payload, str):
                        payload = json.loads(payload)
                    nonce = payload.get("nonce") if isinstance(payload, dict) else None
                    connection.execute(
                        text("UPDATE sos_messages SET nonce = :nonce WHERE message_id = :id"),
                        {"nonce": nonce or message_id, "id": message_id},
                    )
                connection.execute(
                    text(
                        "CREATE UNIQUE INDEX IF NOT EXISTS uq_sos_origin_nonce "
                        "ON sos_messages(origin_id, nonce)"
                    )
                )
        yield

    application = FastAPI(
        title="RELAYX API",
        version="1.0.0",
        description="Versioned SOS ingestion and query API.",
        lifespan=lifespan,
    )
    sessions = sessionmaker(bind=database_engine, autoflush=False, autocommit=False)

    def app_database_session():
        database = sessions()
        try:
            yield database
        finally:
            database.close()

    application.dependency_overrides[get_db] = app_database_session
    application.add_middleware(
        CORSMiddleware,
        allow_origins=[
            "http://localhost:5500",
            "http://127.0.0.1:5500",
            "http://localhost:8080",
            "http://127.0.0.1:8080",
        ],
        allow_methods=["GET", "POST"],
        allow_headers=["Content-Type"],
    )
    application.include_router(v1_router, prefix="/api/v1")

    @application.get("/healthz", response_model=HealthResponse, tags=["health"])
    def health() -> HealthResponse:
        return HealthResponse(status="ok")

    return application


app = create_app()
