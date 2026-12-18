output "load_balancer_dns" {
  description = "Target for the private DNS hostname on the ACM certificate."
  value       = aws_lb.main.dns_name
}

output "cluster_name" {
  value = aws_ecs_cluster.main.name
}

output "service_names" {
  value = { for name, service in aws_ecs_service.app : name => service.name }
}

output "database_endpoint" {
  value = aws_db_instance.main.endpoint
}

output "database_identifier" {
  value = aws_db_instance.main.identifier
}

output "app_secret_arn" {
  value = aws_secretsmanager_secret.app.arn
}

output "admin_secret_arn" {
  value = aws_db_instance.main.master_user_secret[0].secret_arn
}

output "database_operator_security_group_id" {
  value = aws_security_group.role["db-operator"].id
}

output "private_subnet_ids" {
  value = values(aws_subnet.app)[*].id
}
