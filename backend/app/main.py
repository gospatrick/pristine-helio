"""FastAPI entrypoint for Cloud Run `pristine-helio-api`."""

from __future__ import annotations

from typing import Any

from fastapi import Depends, FastAPI, Header, HTTPException, Query, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field

from .config import BackendSettings
from .logging_utils import StructuredLogger
from .repository import (
    AuthenticatedUser,
    BackendRepository,
    BigQueryStorageWriteWarehouse,
    GoogleCloudPubSubPublisher,
    ManagedGcpRepository,
    PubSubPublisher,
    TelemetryWarehouse,
)
from .security import BackendError
from .service import PristineHelioBackendService


class ReserveProfileRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    full_name: str = Field(..., min_length=2, max_length=80)
    username: str = Field(..., min_length=3, max_length=24)


class PairDeviceRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    pairing_code: str = Field(..., min_length=4, max_length=64)
    display_name: str | None = Field(default=None, max_length=64)
    array_zone: str | None = Field(default=None, max_length=64)


class UpdateDeviceMetadataRequest(BaseModel):
    model_config = ConfigDict(extra="allow")
    display_name: str | None = None
    array_zone: str | None = None


class ProvisionDeviceRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    device_id: str = Field(..., min_length=3, max_length=48)
    device_model: str = Field(default="ESP32-S3", max_length=32)
    firmware_version: str | None = Field(default=None, max_length=32)
    key_id: str = Field(default="k1", max_length=24)
    pairing_ttl_seconds: int = Field(default=900, ge=60, le=86400)


class RotateKeyRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    device_id: str = Field(..., min_length=3, max_length=48)
    new_key_id: str = Field(..., min_length=1, max_length=24)


class RevokeCredentialRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    device_id: str = Field(..., min_length=3, max_length=48)
    key_id: str | None = Field(default=None, max_length=24)
    reason: str = Field(default="operator_revoked", max_length=120)


class TransferOwnershipRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    device_id: str = Field(..., min_length=3, max_length=48)
    new_owner_uid: str = Field(..., min_length=1, max_length=128)


class HttpsIngestRequest(BaseModel):
    model_config = ConfigDict(extra="allow")
    device_id: str | None = None


def create_app(
    *,
    settings: BackendSettings | None = None,
    repository: BackendRepository | None = None,
    pubsub: PubSubPublisher | None = None,
    warehouse: TelemetryWarehouse | None = None,
    logger: StructuredLogger | None = None,
) -> FastAPI:
    resolved_settings = settings or BackendSettings.from_env()
    resolved_logger = logger or StructuredLogger()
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
    service = PristineHelioBackendService(
        repository=resolved_repo,
        pubsub=resolved_pubsub,
        warehouse=resolved_warehouse,
        settings=resolved_settings,
        logger=resolved_logger,
    )

    app = FastAPI(title="Pristine Helio Production Telemetry API", version="2.0.0")
    app.state.service = service

    @app.exception_handler(BackendError)
    async def handle_backend_error(_request: Request, exc: BackendError) -> JSONResponse:
        return JSONResponse(
            status_code=exc.status_code,
            content={"error": exc.error_code, "message": str(exc)},
        )

    def current_user(
        authorization: str | None = Header(default=None),
        x_firebase_appcheck: str | None = Header(default=None),
    ) -> AuthenticatedUser:
        return service.authenticate_request(
            authorization_header=authorization,
            app_check_header=x_firebase_appcheck,
        )

    @app.get("/health")
    def health() -> dict[str, Any]:
        return {
            "status": "ok",
            "environment": resolved_settings.environment,
            "schema_version": resolved_settings.schema_version,
            "publishing_interval_seconds": resolved_settings.publishing_interval_seconds,
            "pubsub_topic": resolved_settings.pubsub_telemetry_topic,
        }

    @app.get("/metrics")
    def metrics(user: AuthenticatedUser = Depends(current_user)) -> dict[str, Any]:
        if not user.is_admin:
            raise HTTPException(status_code=403, detail="Admin privileges required.")
        return {"counters": service.get_metrics()}

    @app.post("/api/v1/customers/profile/reserve")
    def reserve_profile(
        body: ReserveProfileRequest,
        authorization: str | None = Header(default=None),
        x_firebase_appcheck: str | None = Header(default=None),
    ) -> dict[str, Any]:
        user = service.authenticate_request(
            authorization_header=authorization,
            app_check_header=x_firebase_appcheck,
            require_verified_email=False,
        )
        return {
            "profile": service.reserve_username_and_create_profile(
                user=user,
                full_name=body.full_name,
                username=body.username,
            )
        }

    @app.get("/api/v1/customers/me/profile")
    def get_my_profile(user: AuthenticatedUser = Depends(current_user)) -> dict[str, Any]:
        return {"profile": service.get_customer_profile(user=user)}

    @app.get("/api/v1/customers/me/devices")
    def list_my_devices(user: AuthenticatedUser = Depends(current_user)) -> dict[str, Any]:
        return {"devices": service.list_customer_devices(user=user)}

    @app.get("/api/v1/devices/{device_id}")
    def get_device(device_id: str, user: AuthenticatedUser = Depends(current_user)) -> dict[str, Any]:
        return {"device": service.get_device_for_user(user=user, device_id=device_id)}

    @app.patch("/api/v1/devices/{device_id}/metadata")
    def patch_device_metadata(
        device_id: str,
        body: UpdateDeviceMetadataRequest,
        user: AuthenticatedUser = Depends(current_user),
    ) -> dict[str, Any]:
        updated = service.update_device_metadata(
            user=user,
            device_id=device_id,
            updates=body.model_dump(exclude_unset=True),
        )
        return {"metadata": updated}

    @app.post("/api/v1/devices/pair")
    def pair_device(
        body: PairDeviceRequest,
        user: AuthenticatedUser = Depends(current_user),
    ) -> dict[str, Any]:
        return service.pair_device_with_code(
            user=user,
            pairing_code=body.pairing_code,
            display_name=body.display_name,
            array_zone=body.array_zone,
        )

    @app.get("/api/v1/devices/{device_id}/history")
    def get_device_history(
        device_id: str,
        from_ms: int | None = Query(default=None),
        to_ms: int | None = Query(default=None),
        limit: int = Query(default=200, ge=1, le=1000),
        user: AuthenticatedUser = Depends(current_user),
    ) -> dict[str, Any]:
        rows = service.get_device_history(
            user=user,
            device_id=device_id,
            from_ms=from_ms,
            to_ms=to_ms,
            limit=limit,
        )
        return {"device_id": device_id, "records": rows}

    @app.get("/api/v1/devices/{device_id}/analytics")
    def get_device_analytics(
        device_id: str,
        days: int = Query(default=7, ge=1, le=90),
        user: AuthenticatedUser = Depends(current_user),
    ) -> dict[str, Any]:
        return service.get_device_analytics(user=user, device_id=device_id, days=days)

    @app.post("/api/v1/admin/devices/provision")
    def provision_device(
        body: ProvisionDeviceRequest,
        user: AuthenticatedUser = Depends(current_user),
    ) -> dict[str, Any]:
        return service.provision_device(
            admin_user=user,
            device_id=body.device_id,
            device_model=body.device_model,
            firmware_version=body.firmware_version,
            key_id=body.key_id,
            pairing_ttl_seconds=body.pairing_ttl_seconds,
        )

    @app.post("/api/v1/admin/devices/rotate-key")
    def rotate_key(
        body: RotateKeyRequest,
        user: AuthenticatedUser = Depends(current_user),
    ) -> dict[str, Any]:
        return service.rotate_device_key(
            admin_user=user,
            device_id=body.device_id,
            new_key_id=body.new_key_id,
        )

    @app.post("/api/v1/admin/devices/revoke")
    def revoke_credentials(
        body: RevokeCredentialRequest,
        user: AuthenticatedUser = Depends(current_user),
    ) -> dict[str, Any]:
        return service.revoke_device_credentials(
            admin_user=user,
            device_id=body.device_id,
            key_id=body.key_id,
            reason=body.reason,
        )

    @app.post("/api/v1/admin/devices/transfer")
    def transfer_ownership(
        body: TransferOwnershipRequest,
        user: AuthenticatedUser = Depends(current_user),
    ) -> dict[str, Any]:
        return service.transfer_device_ownership(
            admin_user=user,
            device_id=body.device_id,
            new_owner_uid=body.new_owner_uid,
        )

    @app.post("/api/v1/ingest/telemetry")
    def ingest_telemetry(
        body: HttpsIngestRequest,
        x_device_id: str | None = Header(default=None),
        x_key_id: str | None = Header(default=None),
        x_device_secret: str | None = Header(default=None),
    ) -> JSONResponse:
        raw_payload = body.model_dump(exclude_unset=True)
        resolved_device_id = (x_device_id or raw_payload.get("device_id") or "").strip()
        resolved_key_id = x_key_id or raw_payload.get("key_id")
        resolved_secret = x_device_secret or raw_payload.get("device_secret")
        status_code, response_body = service.ingest_telemetry_https(
            device_id=resolved_device_id,
            key_id=resolved_key_id,
            device_secret=resolved_secret,
            payload=raw_payload,
        )
        return JSONResponse(status_code=status_code, content=response_body)

    return app


app = create_app()
