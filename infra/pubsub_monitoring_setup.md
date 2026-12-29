# Pub/Sub Reliability, Secret Manager & Cloud Monitoring Setup

## 1. Pub/Sub Topics, Retry Policy & Dead-Letter Queue

```bash
gcloud pubsub topics create pristine-telemetry-v1
gcloud pubsub topics create pristine-telemetry-v1-dlq

gcloud pubsub subscriptions create pristine-telemetry-worker-sub \
  --topic=pristine-telemetry-v1 \
  --push-endpoint="https://YOUR_WORKER_URL/internal/pubsub/telemetry" \
  --push-auth-service-account="pubsub-push-sa@YOUR_PROJECT_ID.iam.gserviceaccount.com" \
  --push-auth-token-audience="https://YOUR_WORKER_URL/internal/pubsub/telemetry" \
  --ack-deadline=30 \
  --min-retry-delay=10s \
  --max-retry-delay=600s \
  --dead-letter-topic=pristine-telemetry-v1-dlq \
  --max-delivery-attempts=5
```

## 2. Secret Manager Setup

```bash
printf "REPLACE_WITH_32_BYTE_RANDOM_SECRET" | \
  gcloud secrets create pristine-helio-ingest-hmac-pepper --data-file=-

gcloud secrets add-iam-policy-binding pristine-helio-ingest-hmac-pepper \
  --member="serviceAccount:pristine-helio-api-sa@YOUR_PROJECT_ID.iam.gserviceaccount.com" \
  --role="roles/secretmanager.secretAccessor"
```

## 3. Cloud Monitoring Alert Policies

Create log-based metrics and alerting policies on:
1. **DLQ Non-Empty**: `pubsub.googleapis.com/subscription/num_undelivered_messages` on `pristine-telemetry-v1-dlq` > `0` for `60s`.
2. **Processing Backlog**: `pubsub.googleapis.com/subscription/oldest_unacked_message_age` on `pristine-telemetry-worker-sub` > `60s`.
3. **Ingestion Latency / Errors**: `run.googleapis.com/request_latencies` p95 > `500ms` or 5xx count > `5` per 5m on `pristine-helio-api` / `pristine-helio-worker`.
4. **Device Heartbeat / Offline Fleet**: Scheduled check or log-based metric on `telemetry.ingested` gaps exceeding `30s` (3x the 10s interval) per active device.
5. **Security Anomalies**: Spike in structured log events `device.auth_failed`, `device.auth_revoked`, or `telemetry.replay_detected`.
