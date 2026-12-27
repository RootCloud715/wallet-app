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
