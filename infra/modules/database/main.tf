variable "env" { type = string }
variable "private_subnet_ids" { type = list(string) }
variable "db_sg_id" { type = string }

resource "random_password" "db" {
  length  = 32
  special = false # keeps the connection URL free of encoding problems
}

resource "random_password" "jwt" {
  length  = 48
  special = false
}

resource "random_password" "admin" {
  length  = 32
  special = false
}

resource "aws_db_subnet_group" "this" {
  name       = "wallet-${var.env}"
  subnet_ids = var.private_subnet_ids
}

resource "aws_db_instance" "this" {
  identifier     = "wallet-${var.env}"
  engine         = "postgres"
  engine_version = "16"
  instance_class = "db.t4g.micro"

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true

  db_name  = "wallet"
  username = "wallet"
  password = random_password.db.result

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [var.db_sg_id]
  publicly_accessible    = false
  multi_az               = false

  # Practice settings only, so destroy works and leaves nothing behind
  backup_retention_period = 0
  skip_final_snapshot     = true
  deletion_protection     = false
}

locals {
  secrets = {
    DATABASE_URL = "postgresql://wallet:${random_password.db.result}@${aws_db_instance.this.address}:5432/wallet?sslmode=require"
    JWT_SECRET   = random_password.jwt.result
    ADMIN_KEY    = random_password.admin.result
  }
}

resource "aws_ssm_parameter" "secret" {
  for_each = toset(["DATABASE_URL", "JWT_SECRET", "ADMIN_KEY"])

  name  = "/wallet/${var.env}/${each.key}"
  type  = "SecureString"
  value = local.secrets[each.key]
}
