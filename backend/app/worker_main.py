"""FastAPI entrypoint for Cloud Run `pristine-helio-worker` (Pub/Sub push consumer)."""

from __future__ import annotations

import base64
import json
from typing import Any

from fastapi import FastAPI, Header, HTTPException
from fastapi.responses import Response
from pydantic import BaseModel

from .config import BackendSettings
from .logging_utils import StructuredLogger
from .repository import (
    BackendRepository,
    BigQueryStorageWriteWarehouse,
    GoogleCloudPubSubPublisher,
    ManagedGcpRepository,
    PubSubPublisher,
    TelemetryWarehouse,
)
from .service import PristineHelioWorkerService


class PubSubPushEnvelope(BaseModel):
    message: dict[str, Any]
    subscription: str = ""
    deliveryAttempt: int = 1


def _verify_pubsub_oidc(authorization: str | None, expected_audience: str) -> None:
    if not authorization or not authorization.lower().startswith("bearer "):
        raise HTTPException(status_code=401, detail="Missing Pub/Sub OIDC bearer token.")
    token = authorization[7:].strip()
    from google.auth.transport import requests as google_requests
    from google.oauth2 import id_token

    id_token.verify_oauth2_token(
        token,
        google_requests.Request(),
        audience=expected_audience or None,
    )


def create_worker_app(
    *,
    settings: BackendSettings | None = None,
    repository: BackendRepository | None = None,
    pubsub: PubSubPublisher | None = None,
    warehouse: TelemetryWarehouse | None = None,
    logger: StructuredLogger | None = None,
) -> FastAPI:
    resolved_settings = settings or BackendSettings.from_env()
    resolved_logger = logger or StructuredLogger("pristine_helio.worker")
    project_id = resolved_settings.resolved_gcp_project

    resolved_repo = repository or ManagedGcpRepository(
        database_url=resolved_settings.firebase_database_url,
        project_id=project_id,
    )
    resolved_pubsub = pubsub or GoogleCloudPubSubPublisher(
        project_id=project_id,
        telemetry_topic=resolved_settings.pubsub_telemetry_topic,
        dlq_topic=resolved_settings.pubsub_dlq_topic,
    )
    resolved_warehouse = warehouse or BigQueryStorageWriteWarehouse(
        project_id=project_id,
        dataset=resolved_settings.bigquery_dataset,
        table=resolved_settings.bigquery_table,
    )
    worker_service = PristineHelioWorkerService(
        repository=resolved_repo,
        pubsub=resolved_pubsub,
        warehouse=resolved_warehouse,
        settings=resolved_settings,
        logger=resolved_logger,
    )

    app = FastAPI(title="Pristine Helio Telemetry Worker", version="2.0.0")
    app.state.worker_service = worker_service

    @app.get("/health")
    def health() -> dict[str, Any]:
        return {"status": "ok", "service": "pristine-helio-worker"}

    @app.post("/internal/pubsub/telemetry")
    def handle_pubsub_push(
        body: PubSubPushEnvelope,
        authorization: str | None = Header(default=None),
    ) -> Response:
        if resolved_settings.pubsub_verify_oidc:
            try:
                _verify_pubsub_oidc(authorization, resolved_settings.pubsub_push_audience)
            except Exception as exc:
                raise HTTPException(status_code=403, detail=f"Invalid OIDC token: {exc}") from exc

        raw_b64 = body.message.get("data")
        if not isinstance(raw_b64, str) or not raw_b64:
            raise HTTPException(status_code=400, detail="Missing base64 Pub/Sub message data.")

        decoded_bytes = base64.b64decode(raw_b64)
        envelope = json.loads(decoded_bytes.decode("utf-8"))
        worker_service.process_batch(
            [envelope],
            delivery_attempt=max(1, body.deliveryAttempt),
        )
        return Response(status_code=204)

    return app


app = create_worker_app()
