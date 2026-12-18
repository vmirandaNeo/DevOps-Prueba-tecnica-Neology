# Entrega y evidencias

## Qué cambié y en qué orden

1. **Ejecución local**: cerrar los puertos de API y PostgreSQL al host. Mejorar los builds multi-stage, los contextos, los usuarios y las sondas. Reparar el lockfile existente para que `npm ci` funcione con la versión fijada de Node/npm.
2. **Seguridad de ejecución**: generar secretos locales, separar el rol de aplicación, versionar DDL y restringir Actuator. Validar el recorrido completo por el ingreso real, no solo el endpoint directo. Actualizar Spring Boot dentro de 3.x y aplicar parches a Tomcat, Jackson y el JDBC de PostgreSQL, sin cambiar la lógica de negocio.
3. **Automatización**: probar Maven y Angular, construir las imágenes una vez, comprobar persistencia y restauración en PostgreSQL, y escanear antes de empaquetar cada release. No se publica al registro desde CI.
4. **AWS**: modelar red, ALB, Fargate, RDS, IAM y secretos. Validar sin credenciales con planes simulados; el despliegue real es un paso posterior y supervisado.
5. **Operación**: correlacionar solicitudes, medir la API, definir SLO y escribir procedimientos de despliegue, rollback, rotación, PITR e incidente. Ensayar el respaldo lógico local con datos sintéticos.

## Reproducir la validación del stack

En Linux, macOS o WSL, con Docker y un puerto local disponible:

```bash
(
  set -e
  export COMPOSE_PROJECT_NAME="parking-check-$(openssl rand -hex 5)"
  export IMAGE_TAG="$COMPOSE_PROJECT_NAME" FRONTEND_PORT=14200
  export POSTGRES_PASSWORD="$(openssl rand -hex 24)"
  export PARKING_APP_PASSWORD="$(openssl rand -hex 24)"
  docker compose build
  ./scripts/verify-compose.sh
  ./scripts/scan-images.sh
)
```

El verificador rechaza un proyecto con contenedores o volúmenes previos. Al terminar solo limpia los recursos del ensayo. Los informes de Trivy quedan en `scan-reports/` (ignorado por Git).

## Evidencia local — 18 de diciembre de 2026

| Comprobación | Resultado |
| --- | --- |
| Maven y Angular | `mvn verify`: 4 pruebas, 0 fallas. `npm ci` y build de producción correctos; npm advierte sobre un peer opcional de PostCSS. |
| Compose PostgreSQL | Tres servicios saludables. Flujo completo por Nginx: `SMOKE TEST CORRECTO`. El ID de la respuesta aparece en ambos logs. Métricas disponibles internamente, HTTP 404 desde el ingreso y rol de aplicación sin permiso `CREATE`. |
| H2 | El recorrido Angular/H2 pasó antes del parche final de Java. Se comprobó también que el JAR final arranca con H2 y responde en salud y `GET /neo/vehiculos`. |
| Recuperación | `RESTORE CORRECTO`: coinciden ambas tablas y la secuencia tras restaurar un dump en una base temporal. |
| IaC | `fmt -check`, `init -backend=false -lockfile=readonly`, `validate` y 2 planes con proveedor simulado correctos. No se ejecutó AWS real. |
| Monitoreo y CI | `promtool check rules` validó dos reglas; `actionlint` validó el workflow localmente. GitHub Actions no se ejecutó en un remoto desde esta copia. |
| Scan de release | **Bloqueado**: Trivy detectó hallazgos HIGH/CRITICAL. No se publicó ni se generó una release. |

El escaneo del backend pasó de **9 críticos y 35 altos** a **2 críticos y 0 altos** tras actualizar Spring Boot a `3.5.16`, Tomcat a `10.1.63`, Jackson a `2.21.7` y el driver PostgreSQL a `42.7.12`. Los dos avisos restantes de Spring MVC apuntan a la línea 7.x (CVE-2026-47884 y CVE-2026-47890); validar alcance y backports disponibles o migrar en un cambio separado. Trivy también detectó hallazgos en la imagen Nginx y sus paquetes Alpine, un binario auxiliar del PostgreSQL local y Angular/tooling. Para desbloquear, actualizar a bases corregidas y planificar el salto desde Angular 18 a una versión soportada, repetir el recorrido y reescanear exactamente los artefactos que se van a promover. El informe de IaC deja como revisión pendiente el egreso HTTPS de las subredes de aplicación y la telemetría de VPC. No se añadieron exclusiones de CVEs para forzar un resultado verde.

## Crear la rama y enviar la entrega

Parte de un **clon limpio** del repositorio original con el remoto correcto. Si el directorio de entrega es una copia sin `.git`, **no** inicialices ahí un historial distinto. Crea la rama en el clon a partir de la referencia base de la invitación.

```bash
# En el clon del repositorio original. Sustituye nombre-apellido.
git fetch origin --tags
git switch -c candidato/nombre-apellido app-base-v1.0.0
```

Si no existe esa etiqueta, usa el commit base indicado en la invitación. Si recibiste el archivo `neology-candidate-changes.tar.gz`, revisa `tar -tzf /ruta/al/archivo` y, desde la raíz de la rama nueva, aplica sus archivos con `tar -xzf /ruta/al/archivo`. Si los cambios están en un directorio separado y no tienes el archivo, transfiere solo los archivos de entrega. Sustituye la ruta absoluta y haz primero una pasada de prueba:

```bash
solution=/ruta/absoluta/a/la/entrega
rsync -aniR \
  --exclude='/.github/modernize/' --exclude='target/' --exclude='node_modules/' \
  --exclude='dist/' --exclude='.angular/' --exclude='.terraform/' \
  --include='.env.example' --exclude='.env*' \
  --exclude='*.tfstate*' --exclude='*.tfvars' --exclude='*.tfvars.json' \
  --exclude='*.tfbackend' --exclude='*.tfplan' --exclude='backend_override.tf' \
  "$solution"/./{.env.example,.gitignore,.github/workflows/ci.yml,README.md,docker-compose.yml,backend,db,docs,frontend,infra,observability,scripts} \
  ./
```

Repite con `-aiR` en lugar de `-aniR` después de inspeccionar la lista. El comando no borra archivos ni copia los documentos internos del entrevistador. No incluyas `.env`, dumps, credenciales, estado, caches ni informes generados.

```bash
git status --short
git add -- .env.example .gitignore .github/workflows/ci.yml README.md docker-compose.yml \
  backend db docs frontend infra observability scripts
git diff --cached --check
git diff --cached --stat
git diff --cached  # revisar el contenido antes de confirmar
git commit -m "feat(devops): preparar entrega reproducible y operación de parking"
git push -u origin candidato/nombre-apellido
```

Si ya estás trabajando en el clon correcto, omite la copia. Puedes separar los commits en contenedores/BD, CI/Terraform y operación. Revisa el workflow de la rama y envía el enlace de la rama o PR y el run al canal de la invitación. **No** etiquetes ni promociones a producción como parte de la prueba.
