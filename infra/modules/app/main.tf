variable "env" { type = string }
variable "subnet_id" { type = string }
variable "sg_id" { type = string }

variable "image_tag" {
  type = string
  validation {
    condition     = can(regex("^[0-9a-f]{40}$", var.image_tag))
    error_message = "Use the full 40-character commit SHA."
  }
}

data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

locals {
  param_path = "arn:aws:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter/wallet/${var.env}"
}

resource "aws_iam_role" "app" {
  name = "wallet-${var.env}-app"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# The managed policy above can read ANY parameter, so deny everything else
resource "aws_iam_role_policy" "params" {
  name = "own-parameters-only"
  role = aws_iam_role.app.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "ssm:GetParameter"
        Resource = "${local.param_path}/*"
      },
      {
        Effect      = "Deny"
        Action      = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath", "ssm:GetParameterHistory"]
        NotResource = [local.param_path, "${local.param_path}/*"]
      }
    ]
  })
}

resource "aws_iam_instance_profile" "app" {
  name = "wallet-${var.env}-app"
  role = aws_iam_role.app.name
}

resource "aws_instance" "app" {
  ami                    = data.aws_ssm_parameter.al2023.insecure_value
  instance_type          = "t3.micro"
  subnet_id              = var.subnet_id
  vpc_security_group_ids = [var.sg_id]
  iam_instance_profile   = aws_iam_instance_profile.app.name

  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    env       = var.env
    region    = data.aws_region.current.region
    image_tag = var.image_tag
  })
  user_data_replace_on_change = true

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1 # keeps the container away from the role's credentials
  }

  root_block_device {
    encrypted = true
  }

  tags = { Name = "wallet-${var.env}-app" }

  depends_on = [aws_iam_role_policy.params, aws_iam_role_policy_attachment.ssm]
}

output "instance_id" { value = aws_instance.app.id }
output "app_url" { value = "http://${aws_instance.app.public_ip}:8000" }
