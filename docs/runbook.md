# Runbook de entrega y operación

## 1. Publicar y desplegar

1. Abrir la rama/PR; exigir el check `validate` de GitHub Actions en `main`. El flujo corre en PR, ramas de candidato y `main`. Solo un push de tag `vX.Y.Z` que pasa **todas** las validaciones genera el paquete SHA + SemVer. Proteger los tags `v*` y crearlos desde un commit aprobado de `main`. No hay permisos de escritura al registro ni despliegue automático en la prueba.
2. Para una entrega autorizada, descargar el paquete del run aprobado, verificar `sha256sum -c SHA256SUMS`, cargar las imágenes con `docker load -i parking-images.tar.gz`, etiquetarlas y subirlas a dos repositorios ECR privados de la cuenta autorizada. En automatización, usar OIDC restringido a repo/ref/ambiente aprobado y permisos de `PutImage` y capas solo en esos repositorios. Habilitar tags inmutables y retener versiones activas y anteriores. Registrar los **digests de manifiesto de ECR**, no los IDs locales, junto con commit, versión, migración y revisión de configuración. Actualizar `image_uris` con dichos digests.
3. En AWS, preparar ACM en región, nombre DNS privado, la conectividad corporativa, ECR, un host de operador privado para RDS y un backend de Terraform independiente por ambiente. Usar S3 cifrado, con versionado y acceso restringido; Terraform ≥ 1.10 permite bloqueo S3 (`use_lockfile = true`). Añadir en un override local ignorado un bloque `backend "s3" {}` y proporcionar bucket/key/region con `-backend-config`; usar roles, no claves en el código. Los archivos `*.tfvars.example` son plantillas, sin secretos. No usar `-target` como procedimiento normal.
4. Con `services_enabled = false`, revisar el plan real contra el estado remoto y aplicar solo con aprobación. Crear el DNS privado al ALB (el hostname debe coincidir con el certificado). Asociar el SG de operador a un host privado autorizado; no abrir RDS al público. Obtener el endpoint con `terraform output -raw database_endpoint`, recuperar el secreto master de `admin_secret_arn` mediante un operador autorizado y conectar con `psql` usando TLS `verify-full` y CA de RDS. No pasar contraseñas en argumentos ni al historial. Para una BD nueva, desde el directorio raíz de la entrega:

   ```bash
   # En el host autorizado, por ejemplo PGHOST=<hostname RDS>; no incluir :5432.
   export PGHOST='<hostname-rds>' PGPORT=5432 PGDATABASE=parking PGUSER=parking_admin
   export PGSSLMODE=verify-full PGSSLROOTCERT=/ruta/al/global-bundle.pem
   psql -X -v ON_ERROR_STOP=1 --single-transaction \
     -f db/sql/001_schema.sql
   psql -X -v ON_ERROR_STOP=1 -c 'CREATE ROLE parking_app LOGIN'
   ```

   En la consola de `psql`, usar `\password parking_app` con una contraseña fuerte nueva, y escribir **esa contraseña como texto plano del valor del secreto** en Secrets Manager, no como JSON, bajo `app_secret_arn`. Usar la consola o un archivo temporal con permisos `0600`, nunca Terraform ni `--secret-string` con el valor literal. Ejecutar `psql -X -v ON_ERROR_STOP=1 --single-transaction -f db/sql/grants.sql`. Comprobar login de `parking_app`, DML y ausencia de permiso de crear tablas. Para una BD existente, sacar snapshot y comparar esquema antes de aplicar cambios aditivos; no volver a ejecutar el SQL de creación.
5. Habilitar servicios solo después de comprobar el esquema, el secreto, los digests y los requisitos de acceso. Revisar `terraform plan -var-file=<ambiente>.tfvars`, aplicar con aprobación y vigilar los eventos de ECS y targets sanos. El circuit breaker retira despliegues que no se estabilizan; no detecta todos los errores funcionales. Desde la red del cliente, probar la SPA y `GET /neo/vehiculos`. Ejecutar escritura de prueba con datos sintéticos **solo en staging**; la sonda de producción es de lectura. Observar por versión latencia, tasa 5xx, conexiones y previsualizar rollback.

El override `backend_override.tf` del paso 3 debe mantenerse fuera de Git. Para producción, resolver primero las limitaciones anotadas en [arquitectura](./arquitectura.md).

## 2. Rollback y configuración

- Stop a nuevas promociones. Confirmar versión/configuración anterior sana, compatibilidad del esquema y de secretos. Si es compatible, revertir en Terraform **los dos digests y los parámetros que cambiaron**, revisar plan y aplicar. Para un incidente urgente, se puede actualizar ECS a la revisión anterior todavía disponible y luego reconciliar ese cambio en IaC antes de reanudar entregas. No asumir que revertir la task definition revierte un secreto `AWSCURRENT`.
- Esperar estabilización, volver a probar lectura/frontend y comprobar descenso de 5xx, latencia y espera de pool. Registrar el tiempo efectivo. Si el esquema no admite la versión anterior, no revertir DDL a ciegas: congelar escrituras, usar una corrección compatible o seguir la recuperación de datos aprobada.

### Rotación de credenciales

- AWS: las tareas leen el valor al arrancar. Para rotación sin corte, preparar una segunda cuenta con permisos idénticos y un segundo secreto; desplegar nombre/ARN nuevos, comprobar nuevas tareas y drenar anteriores antes de revocar login y eliminar permisos del rol viejo. El IaC de la prueba usa un usuario fijo; ese cambio coordinado requiere parametrizar `DB_USERNAME` y el ARN. Para rotación con ventana, pausar tráfico, cambiar la contraseña de `parking_app`, guardar el mismo valor en el secreto y forzar un nuevo despliegue del backend. No reconstruir imágenes; verificar autenticación antes de reabrir tráfico. RDS gestiona la clave master separadamente.
- Local: cambiar el valor en `.env` **no** cambia un rol ya creado. Usar `\password parking_app` desde `docker compose exec database psql -U parking_admin -d parking`, actualizar `.env` y recrear el backend. Si es un entorno desechable confirmado, `docker compose down --volumes` elimina el volumen actual y permite reinicializarlo; no usar con datos a conservar.

## 3. Respaldo y restauración

**Objetivos en AWS:** RPO ≤ 15 min y RTO ≤ 60 min, no medidos en esta entrega. RDS automatiza snapshots y recuperación a punto en el tiempo (7 días dev, 14 prod). Alertar si `LatestRestorableTime` queda a más de 15 min de la hora UTC. Si la pérdida regional entra en alcance, replicar backups a otra región/cuenta y probar acceso KMS. Para un respaldo lógico autorizado, usar `pg_dump --format=custom` con cliente de versión compatible, cifrar/preservar el archivo y restringir acceso por datos sensibles. Un dump diario por sí solo tiene RPO de hasta 24 h.

**Ensayo local verificable** (únicamente datos sintéticos y sin otras escrituras):

```bash
./scripts/smoke-test.sh
time ./scripts/restore-drill.sh
```

El script hace `pg_dump`, restaura en una BD nueva temporal dentro del PostgreSQL local y compara la huella de las dos tablas y su secuencia. Borra la copia y el dump temporal, no la base de origen. Se repite en CI. Este ensayo comprueba restauración lógica, no el RTO de RDS.

**Adoptar el volumen antiguo de la prueba:** antes de cambiar de rama, pausar escrituras y sacar un dump **data-only** con `pg_dump --data-only --no-owner --no-acl --format=custom` desde el PostgreSQL anterior; verificarlo con `pg_restore --list`. Conservar el volumen original. Arrancar la nueva pila con su volumen vacío, detener el backend, restaurar al esquema nuevo con `pg_restore --data-only --single-transaction --exit-on-error` como `parking_admin`, contrastar conteos y estancias y volver a iniciar. Ensayar antes con una copia: si hay conflictos, no sobrescribir ni borrar el volumen anterior.

**PITR en AWS:**

1. Declarar el incidente, registrar hora de inicio y detener escrituras si hay riesgo de divergencia/corrupción. Identificar hora UTC limpia y comprobar `LatestRestorableTime`. Tomar snapshot de la instancia afectada para análisis.
2. Restaurar a **otra** instancia con `aws rds restore-db-instance-to-point-in-time` indicando fuente, nuevo identificador, hora UTC, subnet group y SG de datos, o hacerlo en la consola RDS. Confirmar cifrado, retención, red privada y exportaciones. Validar credenciales de aplicación (pueden llevar una contraseña anterior) y rotar coordinadamente si hace falta.
3. Desde el host privado, comprobar conteos, integridad, secuencia, últimas escrituras y una instancia de backend de prueba con TLS verificado. Estimar pérdida real entre última escritura recuperada y corte. Aprobada la recuperación, actualizar la configuración del endpoint y reconciliar la instancia restaurada con IaC mediante un cambio revisado; **no** aplicar un plan que elimine el origen. Conservar el origen aislado hasta cerrar la ventana de recuperación.
4. Verificar de nuevo el tráfico, liberar escrituras y medir hasta el momento en que restablecen el servicio y la integridad. Ensayar periódicamente con un volumen representativo y registrar brechas de RPO/RTO.

## 4. Incidente: 5xx parciales, latencia y conexiones tras desplegar

| Momento | Acción y señal |
| --- | --- |
| 0–5 min | Nombrar responsable, abrir canal, congelar promociones y registrar hora/digests. Separar errores originados por ALB de fallas de targets; comprobar si se concentran en tareas nuevas. Revisar p95, tasa de 5xx, targets sanos, tareas deseadas/reales y errores de adquisición de conexión. |
| 5–10 min | Contrastar conexiones activas/pendientes del pool con conexiones totales y `max_connections`, CPU/IO, eventos de espera y bloqueos en PostgreSQL. Revisar si la versión nueva cambió `DB_POOL_MAX`, réplicas o la duración de transacciones. Calcular el pico de rolling deploy: con dos tareas y máximo 200%, hasta cuatro pools de ocho conexiones, más otros consumidores y margen RDS. |
| Contención | Si el impacto continúa y se concentra en la versión nueva, detener el rollout y volver al estado sano compatible según la sección 2. Reducir concurrencia o carga no esencial de forma controlada. No escalar backend a ciegas ni aumentar el máximo de conexiones; ambas medidas pueden empeorar el problema. No cancelar sesiones/transacciones sin identificar propietario, impacto y autorización. |
| Recuperación | Exigir targets estables, 5xx y p95 de vuelta a base y conexiones pendientes en cero durante 10 min. Probar lectura desde el ingreso, confirmar con usuarios y comunicar cierre o mitigación parcial, no solo el estado de ECS. |
| Seguimiento | Actualizar a interesados cada 10 min durante la mitigación (impacto, acción, próxima actualización). Hacer postmortem sin culpas con línea de tiempo, dueños y plazos: alertas de pool vs. presupuesto, prueba de carga y despliegue gradual compatible, límites de retry e índices según consultas medidas. |

Consulta agregada de diagnóstico de solo lectura (no expone SQL ni placas; un rol monitor autorizado puede necesitar `pg_monitor` para observar otras sesiones):

```sql
SELECT application_name, state, wait_event_type, count(*)
FROM pg_stat_activity
WHERE datname = current_database()
GROUP BY 1, 2, 3
ORDER BY 4 DESC;
```
