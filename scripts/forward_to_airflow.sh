#!/bin/sh
set -e

AIRFLOW_BASE_URL="http://127.0.0.1:8080"
AIRFLOW_HOST="airflow.lab.local"
AIRFLOW_USER="admin"
AIRFLOW_PASS="admin"
DAG_ID="dynatrace_webhook_listener"

PAYLOAD="$1"
TIMESTAMP=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

echo "[$TIMESTAMP] Webhook recibido"

# 1. Obtener token JWT
TOKEN_RESPONSE=$(curl -s -X POST "$AIRFLOW_BASE_URL/auth/token" \
  -H "Host: $AIRFLOW_HOST" \
  -H "Content-Type: application/json" \
  -d "{\"username\": \"$AIRFLOW_USER\", \"password\": \"$AIRFLOW_PASS\"}")

ACCESS_TOKEN=$(echo "$TOKEN_RESPONSE" | sed -n 's/.*"access_token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')

if [ -z "$ACCESS_TOKEN" ]; then
  echo "[$TIMESTAMP] Error autenticando en Airflow: $TOKEN_RESPONSE" >&2
  exit 1
fi

# 2. Disparar DAG en Airflow 3
TRIGGER_RESPONSE=$(curl -s -w "\n%{http_code}" -X POST "$AIRFLOW_BASE_URL/api/v2/dags/$DAG_ID/dagRuns" \
  -H "Host: $AIRFLOW_HOST" \
  -H "Authorization: Bearer $ACCESS_TOKEN" \
  -H "Content-Type: application/json" \
  -d "{
    \"logical_date\": null,
    \"conf\": {
      \"dynatrace_payload\": $PAYLOAD
    }
  }")

HTTP_CODE=$(echo "$TRIGGER_RESPONSE" | tail -n1)
BODY=$(echo "$TRIGGER_RESPONSE" | sed '$d')

echo "[$TIMESTAMP] Respuesta Airflow ($HTTP_CODE): $BODY"

if [ "$HTTP_CODE" -ge 400 ]; then
  exit 1
fi
