FROM python:3.12-slim

WORKDIR /app

ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

COPY requirements.txt .

RUN pip install --no-cache-dir -r requirements.txt

COPY application.py .
COPY app/ ./app/

# ---- Monitoreo con New Relic (APM) ----
# Valores NO sensibles. La license key NUNCA va en la imagen:
# local: .env (NEW_RELIC_LICENSE_KEY) | AWS: Secrets Manager (NEW_RELIC_SECRET_ARN)
ENV NEW_RELIC_APP_NAME="blacklist-microservice"
ENV NEW_RELIC_LOG=stdout
ENV NEW_RELIC_LOG_LEVEL=info
ENV NEW_RELIC_DISTRIBUTED_TRACING_ENABLED=true


EXPOSE 8000

# El agente de New Relic se inicializa dentro de application.py (modulo WSGI)
CMD ["gunicorn", "--bind", "0.0.0.0:8000", "--workers", "2", "--timeout", "120", "application:application"]
