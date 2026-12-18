mock_provider "aws" {}

variables {
  environment        = "prod"
  vpc_cidr           = "10.41.0.0/16"
  availability_zones = ["us-east-1a", "us-east-1b"]
  client_cidrs       = ["10.100.0.0/16"]
  certificate_arn    = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
  image_uris = {
    frontend = "123456789012.dkr.ecr.us-east-1.amazonaws.com/parking/frontend@sha256:0000000000000000000000000000000000000000000000000000000000000000"
    backend  = "123456789012.dkr.ecr.us-east-1.amazonaws.com/parking/backend@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  }
}

run "bootstrap_keeps_services_stopped" {
  command = plan

  assert {
    condition     = alltrue([for service in aws_ecs_service.app : service.desired_count == 0])
    error_message = "Do not start tasks before schema and secrets are provisioned."
  }
}

run "private_production_services" {
  command = plan
  variables {
    services_enabled = true
  }

  assert {
    condition     = aws_lb.main.internal && alltrue([for svc in aws_ecs_service.app : svc.desired_count == 2 && !svc.network_configuration[0].assign_public_ip])
    error_message = "Production ingress must remain private, with two private tasks per service."
  }
  assert {
    condition     = !aws_db_instance.main.publicly_accessible && aws_db_instance.main.storage_encrypted && aws_db_instance.main.multi_az && aws_db_instance.main.backup_retention_period >= 14
    error_message = "Production PostgreSQL must be private, encrypted, multi-AZ and backed up."
  }
  assert {
    condition     = length(aws_route_table.data.route) == 0 && length(aws_nat_gateway.main) == 2
    error_message = "Data subnets must have no internet route, and app egress must be AZ-local in prod."
  }
}
