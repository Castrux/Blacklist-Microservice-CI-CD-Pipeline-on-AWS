# Punto de entrada WSGI para gunicorn en ECS/Beanstalk (gunicorn carga "application:application").
# New Relic se inicializa aqui (patron oficial para gunicorn: modulo WSGI) y ANTES de
# importar la app para instrumentar Flask/SQLAlchemy desde el inicio.
# Local: NEW_RELIC_LICENSE_KEY del .env | AWS: Secrets Manager via NEW_RELIC_SECRET_ARN.
import os

from app.config import get_newrelic_license_key

# El monitoreo no debe tumbar el servicio: si falla, la app sigue sin agente.
try:
    _newrelic_license_key = get_newrelic_license_key()
    if _newrelic_license_key:
        os.environ["NEW_RELIC_LICENSE_KEY"] = _newrelic_license_key

        import newrelic.agent

        newrelic.agent.initialize()
except Exception as error:
    print(f"ADVERTENCIA: New Relic no se inicializara: {error}")

from app.app import app as application

if __name__ == "__main__":
    application.run()
