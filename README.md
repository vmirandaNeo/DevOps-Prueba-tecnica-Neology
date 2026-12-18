# Entrega DevOps — Estacionamiento Neology

Aplicación funcional de estacionamiento compuesta por un backend en Spring Boot, un frontend en Angular y dos opciones de base de datos:

- **H2 en memoria** para ejecución local rápida.
- **PostgreSQL** al levantar el stack con Docker Compose.

Entrega de [la prueba técnica](./PRUEBA_TECNICA.md). Se mantiene la lógica de negocio. La entrega incluye el stack local, las validaciones de CI, una propuesta verificable de infraestructura AWS y los procedimientos para operar y recuperar el servicio.

| Documento | Contenido |
| --- | --- |
| [Arquitectura y seguridad](./docs/arquitectura.md) | Decisiones, riesgos, secretos y criterios de salida a producción |
| [Runbook](./docs/runbook.md) | Despliegue, rollback, respaldo, restauración e incidente |
| [Observabilidad](./docs/observabilidad.md) | Logs, métricas, SLO y alertas |
| [Entrega y evidencias](./docs/entrega.md) | Validaciones realizadas y pasos para abrir la rama y enviar la entrega |

## Funcionalidad incluida

- Alta de vehículos oficiales, residentes y no residentes.
- Registro de entrada y salida.
- Prevención de dos entradas simultáneas para la misma placa.
- Cobro de residentes a `$0.05` por minuto acumulado.
- Cobro de no residentes a `$0.50` por minuto al salir.
- Vehículos oficiales sin cobro.
- Listado y filtro de vehículos.
- Detalle de vehículo y sus estancias.
- Reporte mensual de residentes.
- Inicio de un nuevo mes, siempre que no existan estancias abiertas.
- Endpoint de salud para validaciones operativas.

Cada minuto iniciado se cobra como un minuto completo. Los importes se manejan con `BigDecimal` para evitar errores de punto flotante.

## Opción 1: levantar todo con Docker Compose

### Requisitos

- Docker Desktop o Docker Engine con Docker Compose v2 y BuildKit.
- Puerto `4200` disponible. Para los scripts: Bash, `curl`, `jq` y OpenSSL.

### Ejecución

Crea `.env` una sola vez. En Linux, macOS o WSL, este bloque genera dos contraseñas distintas y se niega a sobrescribir un `.env` existente:

```bash
(
  set -e
  umask 077
  set -o noclobber
  admin_password="$(openssl rand -hex 24)"
  app_password="$(openssl rand -hex 24)"
  printf 'POSTGRES_DB=parking\nFRONTEND_PORT=4200\nPOSTGRES_PASSWORD=%s\nPARKING_APP_PASSWORD=%s\n' \
    "$admin_password" "$app_password" > .env
)
```

También puedes copiar [`.env.example`](./.env.example) y completar ambas contraseñas antes de ejecutar Compose. No publiques `.env` ni la salida expandida de `docker compose config`. No modifiques las contraseñas de un volumen inicializado sin [rotar los roles](./docs/runbook.md#rotación-de-credenciales).

```bash
docker compose config --quiet
docker compose up --build --wait --wait-timeout 180
docker compose ps
./scripts/smoke-test.sh
```

- Frontend: <http://127.0.0.1:4200>
- Salud del backend: <http://127.0.0.1:4200/actuator/health>
- API: <http://127.0.0.1:4200/neo/vehiculos>

Nginx es el único puerto publicado, en loopback. `FRONTEND_PORT` cambia ese puerto; al ejecutar el smoke test con un puerto alternativo, pasa `FRONTEND_URL=http://127.0.0.1:<puerto>`. Los puertos internos de la API, Actuator y PostgreSQL no se publican.

```bash
docker compose logs --tail=100 backend frontend database
```

Detener sin borrar los datos:

```bash
docker compose down
```

El volumen anterior `parking_postgres_data` no se reutiliza ni se borra. El esquema y los roles se crean una vez en `parking_postgres_data_v2`. Para conservar datos de la versión anterior o ensayar un reset, sigue el [runbook](./docs/runbook.md).

## Opción 2: desarrollo local con H2

### Requisitos

- Java 17 o superior.
- Maven 3.9 o superior.
- Node.js `22.24.0` y npm `10.9.9` (mismas versiones que el build en contenedor).
- Puertos `4200` y `8080` disponibles.

### Terminal 1 — backend

```bash
cd backend
mvn spring-boot:run
```

El perfil predeterminado usa H2 en memoria y la consola web está deshabilitada.

### Terminal 2 — frontend

```bash
cd frontend
npm ci
npm start
```

Abrir <http://127.0.0.1:4200>. El servidor de desarrollo redirige `/neo` y `/actuator` hacia el backend.

## Validación automática

```bash
./scripts/verify.sh              # Maven verify y npm ci + build
./scripts/verify-local-stack.sh  # Alternativa H2; puertos 4200 y 8080 libres
./scripts/smoke-test.sh          # Requiere un stack local levantado; crea datos de prueba
./scripts/restore-drill.sh       # Solo Compose local, con datos de prueba y sin escrituras paralelas
```

El smoke prueba la ruta del navegador a través de Nginx en Compose, el alta, la entrada, la salida, el reporte, el identificador de solicitud y que las métricas no se publican. [GitHub Actions](./.github/workflows/ci.yml) añade el ensayo de restauración y escanea las imágenes, el lockfile y el código de infraestructura. Un escaneo bloqueante no se interpreta como una entrega apta para desplegar.

## Validación manual recomendada

1. Abrir el frontend.
2. Registrar una placa como `RESIDENTE`.
3. Presionar **Registrar entrada**.
4. Confirmar que el estado cambia a **Dentro**.
5. Presionar **Registrar salida**.
6. Abrir **Reporte de residentes** y confirmar el tiempo y el importe.
7. Abrir el detalle del vehículo y revisar la estancia cerrada.
8. Iniciar un nuevo mes y confirmar que el acumulado queda en cero.

## API disponible

| Método | Ruta | Objetivo |
| --- | --- | --- |
| `GET` | `/neo/vehiculos` | Listar vehículos |
| `GET` | `/neo/vehiculos/{placa}` | Consultar vehículo y estancias |
| `POST` | `/neo/vehiculos/oficiales` | Alta de vehículo oficial |
| `POST` | `/neo/vehiculos/residentes` | Alta de vehículo residente |
| `POST` | `/neo/vehiculos/no-residentes` | Alta de vehículo no residente |
| `POST` | `/neo/estancias/entrada` | Registrar entrada |
| `POST` | `/neo/estancias/salida` | Registrar salida y calcular cobro |
| `GET` | `/neo/residentes/pagos` | Generar reporte de residentes |
| `POST` | `/neo/mes/iniciar` | Reiniciar el mes |
| `GET` | `/actuator/health` | Verificar salud del backend |

Ejemplo de alta:

```bash
curl -i -X POST http://127.0.0.1:4200/neo/vehiculos/residentes \
  -H 'Content-Type: application/json' \
  -d '{"placa":"ABC-123"}'
```

Ejemplo de entrada:

```bash
curl -i -X POST http://127.0.0.1:4200/neo/estancias/entrada \
  -H 'Content-Type: application/json' \
  -d '{"placa":"ABC-123"}'
```

## Validar Terraform sin AWS

```bash
terraform -chdir=infra fmt -check -recursive
terraform -chdir=infra init -backend=false -input=false -lockfile=readonly
terraform -chdir=infra validate
terraform -chdir=infra test
```

Los planes de `terraform test` usan un proveedor simulado; no abren una sesión de AWS ni aprovisionan recursos. Los valores de ejemplo no son utilizables para aplicar. Para la revisión de la rama y las pruebas faltantes, consulta [entrega y evidencias](./docs/entrega.md).
