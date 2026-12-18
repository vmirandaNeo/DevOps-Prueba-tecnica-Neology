# Observabilidad

| Señal | Fuente | Uso inicial |
| --- | --- | --- |
| Disponibilidad percibida | Sonda de solo lectura `GET /neo/vehiculos` desde un cliente dentro de la red; respuestas del ALB por ruta | Alertar por fallas repetidas aun sin tráfico; distinguir `5xx` del ALB y del target, y por lo tanto errores que nunca llegaron a la app |
| Latencia y errores HTTP | `http_server_requests_seconds_count`, `_sum`, `_bucket`; segmentar por `uri`, `status`, `release` y `job` | Ver rutas comparables, errores y % de solicitudes rápidas. Las rutas son plantillas, nunca placas ni IDs como etiquetas. |
| Capacidad y saturación | `hikaricp_connections_active`, `hikaricp_connections_max`, `hikaricp_connections_pending`, métricas de JVM, `DatabaseConnections`, CPU y latencia de RDS | Comparar presión por versión; página por saturación sostenida junto con degradación al usuario |
| Logs | Nginx JSON y Spring con campos clave/valor (`request_id`, `method`, `route`, `status`, `duration_ms`) a stdout; awslogs a CloudWatch | El navegador muestra `X-Request-ID` en Network; buscarlo en Spring, y en Nginx local como `backend_request_id`. Nginx genera el ID confiable local; en AWS lo genera Spring. Un error que produce solo el ALB no tiene ID de Spring. |

No enviar cuerpos, tokens ni placas a los logs de acceso; el path parametrizado se registra como plantilla. Configurar redacción, permisos y retención para logs de plataforma (si se habilita el log de acceso del ALB, puede contener URL cruda). En AWS agregar un colector privado, descubrimiento ECS, identidad por ambiente y Alertmanager/SNS; no abrir el puerto al cliente. En Compose:

```bash
docker compose exec -T backend curl -fsS http://127.0.0.1:8081/actuator/prometheus
docker compose logs --tail=100 backend frontend
```

## SLI y objetivos (ventana móvil de 30 días)

- **Disponibilidad de la API:** al menos **99.5%** de solicitudes a `/neo/*` no terminan en `5xx` ni en timeout visto en el ingreso. Las respuestas `4xx` de cliente no son fallas del servicio. Medir en el ingreso cuando esté conectado el pipeline de telemetría del ALB; usar el SLI de targets como indicador de diagnóstico, no como sustituto. Con cero tráfico, reportar sin datos y usar la sonda.
- **Latencia del backend:** al menos **95%** de solicitudes API medidas por Spring completan en **≤ 300 ms**. Incluye errores; leer junto a disponibilidad. En Prometheus, filtrar `job` a un único ambiente:

```promql
sum(increase(http_server_requests_seconds_bucket{application="parking-api",job="parking-prod",uri=~"/neo/.*",le="0.3"}[30d]))
/
sum(increase(http_server_requests_seconds_count{application="parking-api",job="parking-prod",uri=~"/neo/.*"}[30d]))
```

Las [reglas Prometheus](../observability/parking.rules.yml) incluyen un umbral de error de corta duración (requiere tráfico mínimo) y espera de pool. Terraform configura una alarma del target group sin destinos sanos; enviar a un SNS confirmado mediante `alert_topic_arn`. Los umbrales son iniciales: afinar con tráfico real y agregar alertas de consumo de presupuesto en ventanas de 1 h y 6 h.
