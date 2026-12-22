terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Partial configuration: supply bucket and region with
  # `terraform init -backend-config=../backend.hcl`.
  backend "s3" {
    key          = "dev/network/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = local.tags
  }
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "ap-south-1"
}

locals {
  environment  = "dev"
  cluster_name = "platform-${local.environment}"
  tags = {
    Environment = local.environment
    ManagedBy   = "terraform"
    Component   = "network"
    Repository  = "aws-platform-reference"
  }
}

module "vpc" {
  source = "../../../modules/vpc"

  name               = "platform-${local.environment}"
  cidr_block         = "10.20.0.0/16"
  az_count           = 3
  single_nat_gateway = true
  cluster_name       = local.cluster_name
}

output "vpc_id" {
  value = module.vpc.vpc_id
}

output "private_subnet_ids" {
  value = module.vpc.private_subnet_ids
}

output "public_subnet_ids" {
  value = module.vpc.public_subnet_ids
}

output "cluster_name" {
  value = local.cluster_name
}
