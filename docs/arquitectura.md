# Arquitectura y decisiones

```text
Local: navegador -> 127.0.0.1:4200 / Nginx -> API :8080 (red app)
                                                      -> PostgreSQL :5432 (red data)

AWS: red corporativa -> ALB interno :443 -> Nginx :8080 (rutas SPA)
                                         -> Spring :8080 (/neo/*)
                                      checks Spring :8081
                                              Spring -> RDS :5432 (TLS verificado)
```

### Decisiones

1. **Una URL por entorno.** Se conserva la SPA y las rutas relativas `/neo`. En Compose el proxy Nginx resuelve el backend nuevamente tras una recreación; en AWS el balanceador enruta por ruta hacia grupos independientes. No se recompila Angular por ambiente. El proceso Nginx usa UID 101; Java usa UID 10001 y recibe SIGTERM directamente. En Compose ambos usan raíz de solo lectura, `/tmp` temporal, sin capacidades ni escalada. PostgreSQL conserva su inicialización oficial y desciende al usuario `postgres`.
2. **Fargate y RDS antes que Kubernetes.** Dos zonas para ALB, tareas y DB. Las subredes de BD no tienen salida a Internet. Las tareas privadas usan NAT para ECR, CloudWatch y Secrets Manager; dev comparte un NAT, prod tiene un NAT por zona. Para restringir la salida HTTPS aún más, sustituir NAT por endpoints VPC de servicio y revisar el acceso a S3 para capas ECR. El ALB termina TLS; el tráfico ALB–tarea es HTTP dentro de security groups explícitos. RDS usa TLS `verify-full` con el bundle oficial fijado por checksum.
3. **Probar el mismo artefacto antes de promoverlo.** CI usa JDK 17 y Node fijado; `npm ci` usa el lockfile. Las cachés guardan descargas y no sustituyen las validaciones. Docker usa imágenes base fijadas por digest y etapas de compilación separadas, sin pasar credenciales a BuildKit. El backend conserva `curl` para las sondas; apt consulta un repositorio con actualizaciones, así que un rebuild no está garantizado byte a byte. Se promueve el artefacto ya probado, no se recompila para el entorno de destino.
4. **Esquema separado de la aplicación.** SQL versionado para arranque y operación; Hibernate valida, no ejecuta DDL en PostgreSQL. H2 sigue siendo efímero. `parking_app` tiene DML en tablas concretas y uso de la secuencia, sin credenciales de administrador. Los cambios futuros serán aditivos durante una versión y se auditarán en una fase de migración (antes de escalar, adoptar un historial de migraciones automatizado).

### Riesgos y tratamiento

| Riesgo detectado | Tratamiento | Riesgo residual / acción antes de producción |
| --- | --- | --- |
| Contraseña por defecto o secreto dentro de una imagen o del estado | Variables locales obligatorias, contexto de build limitado, Secrets Manager y ARN remoto. Solo el execution role backend lee el secreto de aplicación. | Docker y ECS inyectan variables al arrancar: operadores con acceso al runtime podrían leerlas. Restringir acceso y practicar rotación. |
| Consola H2, métricas y puertos operativos accesibles | H2 deshabilitado. Solo frontend publicado en loopback; Actuator en puerto separado, no en rutas del ALB. | Definir un security group de colector en AWS y permitir solo su acceso a `8081`; no se provisiona un colector. |
| Mutaciones no autenticadas en la API original | ALB **interno** y CIDRs admitidos; sin acceso público. | Los usuarios de la red permitida aún pueden mutar datos. **Antes de producción, exigir identidad y roles en frontend/API, incluyendo autorización del cierre de mes**, auditoría y política de retención de placas. CORS no sustituye autenticación. |
| DDL automático con rol privilegiado | DDL explícito y DML limitado; el CI comprueba que la cuenta de ejecución no puede crear objetos. | Ajustar grants al añadir tablas; ensayar compatibilidad de esquema para rollback. |
| Dependencias o imágenes desactualizadas | Trivy escanea imágenes, lockfile, secretos y Terraform. Vulnerabilidades altas/críticas y secretos bloquean el paquete de release; hallazgos de IaC se generan para revisión. | Actualizar digests y dependencias con PR y revalidación; no habilitar una release hasta que pase el gate. Revisar también separación de estado, IAM y alertas. |
| Saturación de conexiones durante despliegues | Hikari tope 8 por tarea, espera de conexión 2 s, presupuesto incluyendo el doble de tareas del rolling deploy. | Medir `max_connections`, carga y conexiones ajenas; ajustar y alertar antes de crecer. |

### Alcance de infraestructura

El código no crea ECR, el certificado ACM, la DNS privada, el acceso corporativo/VPN, el almacén de estado ni el host privado de operación de BD. Son prerequisitos explícitos. Antes del primer plan real deben revisarse los hallazgos de IaC, en particular la salida HTTPS a Internet y la ausencia de VPC Flow Logs; confirmar protección de borrado y retención en el plan de prod. La ruta de salida se describe en el [runbook](./runbook.md); ninguna cuenta AWS o publicación es necesaria para evaluar la entrega.
