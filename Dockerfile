FROM almir/webhook:latest

# Cambiar a root para instalar paquetes en Alpine
USER root

# Instalar curl, certificados SSL y zona horaria
RUN apk add --no-cache curl ca-certificates tzdata

# Crear directorios de trabajo y asignar permisos
RUN mkdir -p /etc/webhook /scripts

# Copiar configuracion y scripts
COPY hooks.json /etc/webhook/hooks.json
COPY scripts/forward_to_airflow.sh /scripts/forward_to_airflow.sh

# Asegurar formato Unix y permisos de ejecucion
RUN sed -i 's/\r$//' /scripts/forward_to_airflow.sh && \
    chmod +x /scripts/forward_to_airflow.sh && \
    chown -R webhook:webhook /etc/webhook /scripts

# Volver al usuario sin privilegios
USER webhook

EXPOSE 9000

ENTRYPOINT ["/usr/local/bin/webhook"]
CMD ["-verbose", "-hooks=/etc/webhook/hooks.json", "-hotreload"]