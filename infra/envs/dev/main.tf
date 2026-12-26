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

