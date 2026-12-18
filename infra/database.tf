resource "aws_db_subnet_group" "main" {
  name       = local.name
  subnet_ids = values(aws_subnet.data)[*].id
}

resource "aws_db_instance" "main" {
  identifier                      = local.name
  engine                          = "postgres"
  engine_version                  = "16"
  instance_class                  = var.db_instance_class
  db_name                         = "parking"
  username                        = "parking_admin"
  manage_master_user_password     = true
  allocated_storage               = 20
  max_allocated_storage           = 100
  storage_type                    = "gp3"
  storage_encrypted               = true
  publicly_accessible             = false
  db_subnet_group_name            = aws_db_subnet_group.main.name
  vpc_security_group_ids          = [aws_security_group.role["database"].id]
  deletion_protection             = var.environment == "prod"
  skip_final_snapshot             = var.environment != "prod"
  final_snapshot_identifier       = var.environment == "prod" ? "${local.name}-final" : null
  copy_tags_to_snapshot           = true
  multi_az                        = var.environment == "prod"
  backup_retention_period         = var.environment == "prod" ? 14 : 7
  auto_minor_version_upgrade      = true
  enabled_cloudwatch_logs_exports = ["postgresql", "upgrade"]
}

# Terraform owns only secret metadata. A designated operator writes the value.
resource "aws_secretsmanager_secret" "app" {
  name                    = "${local.name}/database-app"
  recovery_window_in_days = 7
}
