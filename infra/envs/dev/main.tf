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
    tags = { Project = "wallet", Env = "dev" }
  }
}

variable "my_ip" { type = string }

module "network" {
  source = "../../modules/network"
  env    = "dev"
  my_ip  = var.my_ip
}

module "database" {
  source             = "../../modules/database"
  env                = "dev"
  private_subnet_ids = module.network.private_subnet_ids
  db_sg_id           = module.network.db_sg_id
}
variable "image_tag" { type = string }

module "app" {
  source     = "../../modules/app"
  env        = "dev"
  subnet_id  = module.network.public_subnet_id
  sg_id      = module.network.app_sg_id
  image_tag  = var.image_tag
  depends_on = [module.database, module.network]
}

output "app_url" { value = module.app.app_url }
output "instance_id" { value = module.app.instance_id }
