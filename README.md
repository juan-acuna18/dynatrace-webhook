# Dynatrace Webhook Bridge para Apache Airflow 3.2.2

Puente ligero y seguro desplegado en AWS EC2 que recibe alertas HTTP/HTTPS desde **Dynatrace Workflows**, valida su autenticidad y dispara dinámicamente DAGs en **Apache Airflow 3.2.2** (ejecutándose en un clúster K3s privado conectado mediante túnel SSH inverso).

---

## Arquitectura del Flujo

```text
[Dynatrace Workflow]
        │  HTTPS POST (Puerto 443)
        ▼
[Caddy Reverse Proxy (caddy-ssl)] ──► Terminación TLS (Certificado interno / sin SNI)
        │  HTTP POST (127.0.0.1:9000)
        ▼
[adnanh/webhook (dynatrace-webhook)] ──► Valida header X-Webhook-Token
        │  Ejecuta /scripts/forward_to_airflow.sh
        ▼
[Túnel SSH Inverso (127.0.0.1:8080)] ──► Reenvía tráfico al Ingress de K3s
        │  POST /auth/token (JWT) + POST /api/v2/dags/{dag_id}/dagRuns
        ▼
[Apache Airflow 3.2.2 (K3s)] ──► Ejecuta el DAG dynatrace_webhook_listener
```

---

## Estructura del Proyecto

```text
dynatrace-webhook/
├── Dockerfile                    # Imagen personalizada basada en almir/webhook con curl
├── Caddyfile                     # Configuración del proxy inverso HTTPS (puerto 443)
├── hooks.json                    # Reglas de enrutamiento y validación de token del webhook
├── scripts/
│   └── forward_to_airflow.sh     # Script que autentica en Airflow 3 (JWT) y dispara el DAG
├── caddy-data/                   # Persistencia de certificados TLS internos (ignorar en Git)
└── README.md                     # Documentación del proyecto
```

---

## Requisitos Previos

1. **Instancia AWS EC2** con Docker instalado y el puerto **TCP 443** abierto en el Security Group para tráfico entrante.
2. **Túnel SSH Inverso activo** exponiendo el API Server de Airflow 3.2.2 en `127.0.0.1:8080` dentro de la EC2:
   ```bash
   ssh -N -R 127.0.0.1:8080:<IP_INGRESS_AIRFLOW>:80 ec2-user@3.238.6.24
   ```
3. **DAG `dynatrace_webhook_listener`** desplegado y activo (unpaused) en Airflow 3.2.2.

---

## Despliegue y Construcción

### 1. Configurar credenciales
Asegúrate de definir los valores reales en los siguientes archivos antes de levantar los servicios:

* **`hooks.json`**: El encabezado HTTP personalizado X-Webhook-Token enviado desde la acción HTTP de Dynatrace coincida con el token definido en hooks.json" para que quede exacto para tu equipo.
* **`scripts/forward_to_airflow.sh`**: Configura las variables `AIRFLOW_USER`, `AIRFLOW_PASS`, `AIRFLOW_HOST` (`airflow.lab.local`) y `DAG_ID` (`dynatrace_webhook_listener`).

### 2. Construir la imagen del Webhook
Desde la carpeta raíz `~/dynatrace-webhook/`:

```bash
docker build -t dynatrace-webhook:1.0 .
```

### 3. Levantar los contenedores
Ambos contenedores utilizan `--network host` para comunicarse directamente a través de `127.0.0.1` con el túnel SSH y entre sí:

```bash
# 1. Servicio receptor de webhooks (Puerto 9000)
docker run -d \
  --name dynatrace-webhook \
  --restart always \
  --network host \
  --memory="128m" \
  -v ~/dynatrace-webhook/hooks.json:/etc/webhook/hooks.json:ro \
  -v ~/dynatrace-webhook/scripts:/scripts:ro \
  dynatrace-webhook:1.0

# 2. Proxy inverso HTTPS con Caddy (Puerto 443)
docker run -d \
  --name caddy-ssl \
  --restart always \
  --network host \
  -v ~/dynatrace-webhook/Caddyfile:/etc/caddy/Caddyfile:ro \
  -v ~/dynatrace-webhook/caddy-data:/data \
  caddy
```

---

## Pruebas de Validación

### Prueba local (directo al Webhook en puerto 9000)
```bash
curl -i -X POST http://127.0.0.1:9000/hooks/dynatrace \
  -H "Content-Type: application/json" \
  -H "X-Webhook-Token: <TU_WEBHOOK_TOKEN>" \
  -d '{
    "source": "dynatrace",
    "event_id": "P-TEST-01",
    "problem_title": "Prueba local webhook",
    "severity": "RESOURCE_CONTENTION"
  }'
```

### Prueba completa (HTTPS público vía Caddy en puerto 443)
Se utiliza `-k` debido a que Caddy emplea un certificado autofirmado interno (`tls internal`) para la IP pública:

```bash
curl -i -k -X POST https://3.238.6.24/hooks/dynatrace \
  -H "Content-Type: application/json" \
  -H "X-Webhook-Token: <TU_WEBHOOK_TOKEN>" \
  -d '{
    "source": "dynatrace",
    "event_id": "P-TEST-02",
    "problem_title": "Prueba completa HTTPS Caddy -> Airflow",
    "severity": "AVAILABILITY"
  }'
```

---

## Configuración en Dynatrace Workflow

En la acción **HTTP Request** del flujo de trabajo en Dynatrace:

* **Method:** `POST`
* **URL:** `https://3.238.6.24/hooks/dynatrace`
* **Headers:**
  * `Content-Type`: `application/json`
  * `X-Webhook-Token`: `<TU_WEBHOOK_TOKEN>`
* **SSL / TLS Verification:** Deshabilitada (certificado autofirmado en IP directa).
* **Body / Payload:** JSON con los detalles del evento/problema de Dynatrace (ej. `{{ event() }}`).

---

## Operación y Troubleshooting

* **Ver logs del receptor de webhooks:**
  ```bash
  docker logs -f --tail 50 dynatrace-webhook
  ```
* **Ver logs del proxy HTTPS (Caddy):**
  ```bash
  docker logs -f --tail 50 caddy-ssl
  ```
* **Recargar cambios en `Caddyfile` sin reiniciar:**
  ```bash
  docker exec caddy-ssl caddy reload --config /etc/caddy/Caddyfile
  ```
* **Verificar estado del túnel SSH hacia Airflow:**
  ```bash
  curl -i -H "Host: airflow.lab.local" http://127.0.0.1:8080/api/v2/version
  ```

### Errores Comunes
* **`exit status 6` en `dynatrace-webhook`:** Problema de resolución de host o red; verificar que el contenedor corra con `--network host` y apunte a `127.0.0.1:8080`.
* **`tlsv1 alert internal error` en Caddy:** Verificar que el `Caddyfile` mantenga `default_sni 3.238.6.24` en el bloque global para aceptar conexiones directas por IP sin SNI.
* **Error `502 Bad Gateway` o conexión rechazada hacia `8080`:** El túnel SSH inverso hacia el clúster K3s se desconectó y debe restablecerse.
