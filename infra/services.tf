locals {
  services = {
    frontend = { cpu = 256, memory = 512, health_path = "/healthz", health_port = "traffic-port" }
    backend  = { cpu = 512, memory = 1024, health_path = "/actuator/health/readiness", health_port = "8081" }
  }
  repository_arns = {
    for service, image in var.image_uris : service =>
    "arn:aws:ecr:${var.region}:${split(".", image)[0]}:repository/${regex("^[^/]+/(.+)@sha256:", image)[0]}"
  }
}

resource "aws_cloudwatch_log_group" "service" {
  for_each          = local.services
  name              = "/ecs/${local.name}/${each.key}"
  retention_in_days = 30
}

resource "aws_iam_role" "execution" {
  for_each = local.services
  name     = "${local.name}-${each.key}-execution"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "ecs-tasks.amazonaws.com" } }]
  })
}

resource "aws_iam_role_policy" "execution" {
  for_each = local.services
  role     = aws_iam_role.execution[each.key].name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      { Effect = "Allow", Action = ["ecr:GetAuthorizationToken"], Resource = "*" },
      { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"], Resource = local.repository_arns[each.key] },
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.service[each.key].arn}:log-stream:*" }
      ], each.key == "backend" ? [
      { Effect = "Allow", Action = ["secretsmanager:GetSecretValue"], Resource = aws_secretsmanager_secret.app.arn }
    ] : [])
  })
}

resource "aws_ecs_cluster" "main" {
  name = local.name
}

resource "aws_lb" "main" {
  name                       = local.name
  internal                   = true
  load_balancer_type         = "application"
  subnets                    = values(aws_subnet.app)[*].id
  security_groups            = [aws_security_group.role["alb"].id]
  drop_invalid_header_fields = true
}

resource "aws_lb_target_group" "service" {
  for_each             = local.services
  name                 = "${local.name}-${each.key}"
  port                 = 8080
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = aws_vpc.main.id
  deregistration_delay = 30
  health_check {
    path                = each.value.health_path
    port                = each.value.health_port
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
    matcher             = "200"
  }
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.main.arn
  port              = 443
  protocol          = "HTTPS"
  certificate_arn   = var.certificate_arn
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.service["frontend"].arn
  }
}

resource "aws_lb_listener_rule" "api" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 10
  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.service["backend"].arn
  }
  condition {
    path_pattern {
      values = ["/neo/*"]
    }
  }
}

resource "aws_ecs_task_definition" "service" {
  for_each                 = local.services
  family                   = "${local.name}-${each.key}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = each.value.cpu
  memory                   = each.value.memory
  execution_role_arn       = aws_iam_role.execution[each.key].arn
  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }
  container_definitions = jsonencode([{
    name        = each.key
    image       = var.image_uris[each.key]
    essential   = true
    stopTimeout = 30
    portMappings = [for port in(each.key == "backend" ? [8080, 8081] : [8080]) :
    { containerPort = port, protocol = "tcp" }]
    environment = each.key == "backend" ? [
      { name = "DB_URL", value = "jdbc:postgresql://${aws_db_instance.main.endpoint}/parking?sslmode=verify-full&sslrootcert=/app/rds-global-bundle.pem" },
      { name = "DB_USERNAME", value = "parking_app" },
      { name = "RELEASE_VERSION", value = split("@", var.image_uris.backend)[1] }
    ] : []
    secrets = each.key == "backend" ? [{
      name = "DB_PASSWORD", valueFrom = aws_secretsmanager_secret.app.arn
    }] : []
    healthCheck = {
      command = each.key == "backend" ? [
        "CMD-SHELL", "curl -fsS --max-time 2 http://127.0.0.1:8081/actuator/health/liveness || exit 1"
        ] : [
        "CMD-SHELL", "wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1"
      ]
      interval    = 15
      timeout     = 3
      retries     = 3
      startPeriod = 45
    }
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.service[each.key].name
        awslogs-region        = var.region
        awslogs-stream-prefix = "ecs"
      }
    }
  }])
}

resource "aws_ecs_service" "app" {
  for_each                           = local.services
  name                               = each.key
  cluster                            = aws_ecs_cluster.main.id
  task_definition                    = aws_ecs_task_definition.service[each.key].arn
  launch_type                        = "FARGATE"
  platform_version                   = "1.4.0"
  desired_count                      = var.services_enabled ? (var.environment == "prod" ? 2 : 1) : 0
  health_check_grace_period_seconds  = 90
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }
  network_configuration {
    subnets          = values(aws_subnet.app)[*].id
    security_groups  = [aws_security_group.role[each.key].id]
    assign_public_ip = false
  }
  load_balancer {
    target_group_arn = aws_lb_target_group.service[each.key].arn
    container_name   = each.key
    container_port   = 8080
  }
  depends_on = [aws_lb_listener.https, aws_lb_listener_rule.api, aws_iam_role_policy.execution, aws_route_table_association.app]
}
