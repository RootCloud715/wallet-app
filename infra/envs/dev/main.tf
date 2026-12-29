terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "ap-south-1"
  default_tags {
    tags = { Project = "wallet", Env = var.env }
  }
}

module "network" {
  source = "../../modules/network"
  env    = var.env
  my_ip  = var.my_ip
}

module "database" {
  source             = "../../modules/database"
  env                = var.env
  private_subnet_ids = module.network.private_subnet_ids
  db_sg_id           = module.network.db_sg_id
}

module "app" {
  source     = "../../modules/app"
  env        = var.env
  subnet_id  = module.network.public_subnet_id
  sg_id      = module.network.app_sg_id
  image_tag  = var.image_tag
  depends_on = [module.database, module.network]
}

output "app_url" { value = module.app.app_url }
output "instance_id" { value = module.app.instance_id }
