# Blacklist Microservice

Microservicio REST desarrollado en Python con Flask y PostgreSQL para registrar y consultar correos electrónicos en una lista negra. La aplicación usa JWT para proteger los endpoints de la lista, se despliega en AWS ECS (Fargate) mediante CodePipeline, CodeBuild y CodeDeploy, e incluye monitoreo APM con New Relic. Las pruebas unitarias viven en `tests/` y `buildspec.yml` las ejecuta en AWS CodeBuild antes de construir y publicar la imagen Docker en Amazon ECR. 

## 1. Requisitos previos

Instalar y tener disponible:

- Python 3.12. `buildspec.yml` selecciona esa versión en CodeBuild.
- PostgreSQL, solo para ejecutar la API en local. Las pruebas usan SQLite en memoria.
- Git.
- Postman.

## 2. Descargar el proyecto

```bash
git clone https://github.com/cchantryt/blacklist-microservice.git
cd blacklist-microservice
```

## 3. Crear y activar el entorno virtual

En Windows PowerShell:

```powershell
python -m venv venv
.\venv\Scripts\Activate.ps1
```

Si PowerShell bloquea la activación, se puede usar directamente el ejecutable del entorno:

```powershell
.\venv\Scripts\python.exe -m pip install -r requirements.txt
```

## 4. Instalar las dependencias

Con el entorno virtual activado, las dependencias de ejecución (las mismas que instala la imagen Docker):

```powershell
python -m pip install -r requirements.txt
```

Para ejecutar las pruebas, localmente o en CodeBuild, instalar también las de desarrollo. Ese archivo incluye `requirements.txt`, `pytest` y `pytest-cov`, y no entra en la imagen Docker:

```powershell
python -m pip install -r requirements-dev.txt
```

## 5. Configurar el entorno local

Crear una base de datos llamada `blacklist_db` en PostgreSQL.

Copiar `.env.example` y renombrar la copia a `.env`. En ese archivo, configurar `DATABASE_URL` con la URI completa de PostgreSQL y `JWT_SECRET_KEY` con una clave secreta larga y propia. No subir `.env` a GitHub. Opcionalmente, agregar `NEW_RELIC_LICENSE_KEY` y `NEW_RELIC_APP_NAME` para monitoreo local (ver la sección 8).

## 6. Ejecutar el microservicio

Desde la carpeta raíz del proyecto:

```powershell
python -m app.app
```

La aplicación estará disponible en `http://127.0.0.1:5000/`.

La aplicación crea las tablas al iniciar si la conexión a PostgreSQL está disponible. También expone:

- `GET /`: devuelve el estado, la versión y el nombre de la instancia.
- `GET /health`: comprueba el estado de la aplicación y la conexión a PostgreSQL.

### Ejecutar con Docker

La imagen productiva se construye con el `Dockerfile` del repositorio:

```powershell
docker build -t blacklist-microservice:local .
docker run -d --name blacklist-app -p 8000:8000 --env-file .env blacklist-microservice:local
```

Con Gunicorn, igual que en ECS, la app escucha en el puerto 8000: `http://localhost:8000/`. Si
PostgreSQL corre en el host o en otro contenedor, usar `host.docker.internal` como host en
`DATABASE_URL`: dentro del contenedor, `localhost` no apunta a la máquina anfitriona.

## 7. Despliegue en AWS ECS (Fargate)

El despliegue productivo usa CodePipeline: CodeBuild ejecuta las pruebas, construye la imagen
Docker y la publica en Amazon ECR; CodeDeploy realiza el despliegue azul/verde sobre el servicio
de ECS. Elastic Beanstalk ya no se usa.

- **`taskdef.json`**: definición de la tarea Fargate (256 CPU / 512 MB) con el contenedor
  `blacklist-container` escuchando en el puerto 8000 y logs en CloudWatch
  (`/ecs/blacklist-microservice`).
- **`appspec.yml`**: define el TargetService de CodeDeploy (contenedor `blacklist-container`,
  puerto 8000) para el despliegue azul/verde detrás del balanceador.
- **`imageDetail.json`**: lo genera CodeBuild con la URI exacta de la imagen publicada en ECR.

El contenedor arranca con Gunicorn (el `CMD` del Dockerfile) cargando `application:application`;
el agente de New Relic se inicializa dentro de `application.py` antes de importar la aplicación.

### Variables de entorno y secretos

La tarea obtiene su configuración de las variables del task definition y de AWS Secrets Manager,
que la aplicación lee con boto3 usando el rol de la tarea (`blacklistEcsTaskRole`):

- `DB_SECRET_ARN`: nombre del secreto con credenciales de PostgreSQL o `DATABASE_URL`
  (`blacklist/database`).
- `JWT_SECRET_ARN`: nombre del secreto con la clave JWT, texto plano o JSON con
  `JWT_SECRET_KEY` (`blacklist/jwt`).
- `NEW_RELIC_SECRET_ARN`: nombre del secreto con la INGEST license key de New Relic
  (`blacklist/newrelic`).
- `NEW_RELIC_APP_NAME`: nombre de la aplicación en APM (`blacklist-microservice-prod`).
- `AWS_REGION`: región de AWS de los secretos (`us-east-2`).

El rol de la tarea necesita permiso `secretsmanager:GetSecretValue` sobre los secretos
anteriores. El ID de cuenta de los ARN del task definition se reemplaza automáticamente en
CodeBuild. No publicar credenciales ni valores secretos en el repositorio: la license key de
New Relic vive solo en Secrets Manager.

## 8. Monitoreo con New Relic (APM)

El agente de Python de New Relic (`newrelic` en `requirements.txt`) instrumenta Flask, SQLAlchemy
y Gunicorn sin cambios en el código de los endpoints: `application.py` lo inicializa antes de
importar la app y, si la inicialización falla, el servicio continúa funcionando sin monitoreo.

- **Local**: definir `NEW_RELIC_LICENSE_KEY` y `NEW_RELIC_APP_NAME` (p. ej.
  `blacklist-microservice-dev`) en `.env`. Sin license key el agente queda inactivo y la app
  arranca con normalidad.
- **AWS**: la license key nunca se versiona; la app la lee de Secrets Manager mediante
  `NEW_RELIC_SECRET_ARN`.
- **Activación perezosa**: el agente conecta con el primer request (en ECS, el health check del
  balanceador lo activa). Tras generar tráfico, en los logs aparecen `New Relic Python Agent
  (14.3.0)` y `Reporting to: https://one.newrelic.com/...` (`docker logs` en local, CloudWatch
  en ECS).
- **En la UI**: en 2-5 minutos la aplicación aparece en APM & Services con Summary,
  Transactions, Databases (queries de PostgreSQL), Errors Inbox y métricas de CPU/memoria del
  contenedor.
- Las pruebas unitarias nunca inicializan el agente: `tests/conftest.py` retira
  `NEW_RELIC_SECRET_ARN` y `NEW_RELIC_LICENSE_KEY`.
- Opcional: crear un monitor Synthetics de disponibilidad (ping) contra `/health` de la URL
  pública del balanceador.

## 9. Generar un token JWT

El token se firma con la misma clave configurada en `JWT_SECRET_KEY` o almacenada en `JWT_SECRET_ARN`. El token generado localmente solo funcionará contra AWS si se usa exactamente la misma clave de producción.

### Local usando `.env`

```powershell
python -c "from app.app import app; from flask_jwt_extended import create_access_token; app.app_context().push(); print(create_access_token(identity='postman-client'))"
```

### Usando el secreto JWT de AWS

Con credenciales AWS que tengan permiso para leer el secreto:

```powershell
$env:JWT_SECRET_ARN = "ARN_DEL_SECRETO_JWT"
python -c "from app.config import get_jwt_secret_key; from flask import Flask; from flask_jwt_extended import JWTManager, create_access_token; a=Flask(__name__); a.config['JWT_SECRET_KEY']=get_jwt_secret_key(); a.config['JWT_ACCESS_TOKEN_EXPIRES']=False; JWTManager(a); a.app_context().push(); print(create_access_token(identity='postman-client'))"
```

Copiar el token generado y enviarlo en el encabezado `Authorization` usando el esquema `Bearer`.

## 10. Probar los endpoints

Las solicitudes a `/blacklists` requieren autenticación JWT mediante un encabezado `Authorization` con esquema `Bearer`. Los endpoints `/` y `/health` no requieren token.

### Registrar un correo

- Método: `POST`
- URL local: `http://127.0.0.1:5000/blacklists`
- Body → raw → JSON:

```json
{
  "email": "prueba@example.com",
  "app_uuid": "123e4567-e89b-12d3-a456-426614174000",
  "blocked_reason": "Prueba del microservicio"
}
```

Se espera una respuesta `201 Created` si el correo se registra correctamente. Si el correo ya existe, la API responde `409 Conflict`.

### Consultar un correo

- Método: `GET`
- URL: `http://127.0.0.1:5000/blacklists/prueba@example.com`

Se espera una respuesta JSON que indique si el correo está en la lista negra y su motivo de bloqueo.

También se puede importar la colección de Postman incluida en la carpeta `postman/` y configurar la variable `baseURL`.

## 11. Ejecutar las pruebas unitarias

Instalar antes `requirements-dev.txt`. `pytest` no está en `requirements.txt`.

`tests/conftest.py` deja el entorno aislado: fija `DATABASE_URL` a SQLite en memoria, define una clave JWT de prueba y retira `DB_SECRET_ARN`, `JWT_SECRET_ARN`, `NEW_RELIC_SECRET_ARN` y `NEW_RELIC_LICENSE_KEY` para que las pruebas no llamen a Secrets Manager ni activen el agente de New Relic. Cada prueba crea y borra sus tablas. No hace falta PostgreSQL ni un archivo `.env`.

Los escenarios de `tests/test_app.py` cubren:

- `GET /`: estado, nombre del servicio, versión e instancia.
- `GET /health`: base de datos disponible y respuesta `503` si no se puede consultar.
- `POST /blacklists`: alta `201`, IP y fecha de creación, `401` sin token, `400` por email, `app_uuid` o `blocked_reason` de más de 255 caracteres, y `409` si el correo ya existe aunque cambie el uso de mayúsculas.
- `GET /blacklists/<email>`: correo bloqueado, correo ausente (`blacklisted` en falso) y `401` sin token.
- `404` en una ruta que no existe.

Para ejecutarlas:

```powershell
.\venv\Scripts\python.exe -m pip install -r requirements-dev.txt
.\venv\Scripts\python.exe -m pytest tests -q
```

El resultado esperado es que todos los escenarios finalicen correctamente. CodeBuild usa el mismo conjunto con reporte JUnit y cobertura:

```powershell
.\venv\Scripts\python.exe -m pytest tests -v --junitxml=reports/junit.xml --cov=app --cov-report=term --cov-report=xml:reports/coverage.xml
```

## 12. Integración continua en AWS CodeBuild

`buildspec.yml` describe la compilación: ejecuta las pruebas, construye la imagen Docker y la publica en Amazon ECR. El despliegue en ECS lo hace CodeDeploy con los artifacts generados.

1. **install.** Selecciona Python 3.12, comprueba que SQLite está disponible e instala `requirements-dev.txt`.
2. **pre_build.** Crea la carpeta `reports/`, calcula el ID de cuenta desde el ARN del build, autentica Docker en Amazon ECR y define la URI del repositorio y el tag de la imagen (hash del commit).
3. **build.** Ejecuta `pytest` sobre `tests/`; si una prueba falla, la fase termina con error y CodeBuild marca la compilación como FAILED. Luego construye la imagen Docker y le aplica los tags.
4. **post_build.** Si las pruebas pasaron, publica la imagen en ECR (tag del commit y `latest`), genera `imageDetail.json` y reemplaza `<AWS_ACCOUNT_ID>` en `taskdef.json`. Si no, termina sin publicar nada.
5. **reports.** Publica `reports/junit.xml` (JUnit) y `reports/coverage.xml` (Cobertura).
6. **artifacts.** `appspec.yml`, `taskdef.json` e `imageDetail.json`, que CodeDeploy usa para el despliegue azul/verde. No incluyen `tests/`, `requirements-dev.txt` ni `.env`.

## Notas

- No subir los archivos `.env`, secretos ni la carpeta `venv/` a GitHub.
- New Relic no envía telemetría sin license key; en AWS depende del secreto `blacklist/newrelic` y del permiso `secretsmanager:GetSecretValue` del rol de la tarea.
- Cada integrante debe configurar su propia base de datos y sus variables de entorno.
- Si aparece un error de PostgreSQL o de sus controladores, revisar la instalación local antes de probar los endpoints. Las pruebas unitarias no usan PostgreSQL.
