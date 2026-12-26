terraform {
  required_version = ">= 1.11"

  backend "s3" {
    bucket       = "wallet-tfstate-784917519870"
    key          = "prod/terraform.tfstate"
    region       = "ap-south-1"
    encrypt      = true
    use_lockfile = true
  }
}
