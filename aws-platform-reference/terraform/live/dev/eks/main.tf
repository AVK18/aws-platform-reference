terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = ">= 4.0"
    }
  }

  backend "s3" {
    key          = "dev/eks/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Environment = "dev"
      ManagedBy   = "terraform"
      Component   = "eks"
      Repository  = "aws-platform-reference"
    }
  }
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "ap-south-1"
}

variable "state_bucket" {
  description = "S3 bucket holding Terraform state, used to read the network stack's outputs."
  type        = string
}

# The EKS stack reads network outputs instead of managing the VPC itself,
# so a bad EKS change cannot plan a VPC replacement.
data "terraform_remote_state" "network" {
  backend = "s3"

  config = {
    bucket = var.state_bucket
    key    = "dev/network/terraform.tfstate"
    region = var.region
  }
}

module "eks" {
  source = "../../../modules/eks"

  cluster_name        = data.terraform_remote_state.network.outputs.cluster_name
  kubernetes_version  = "1.33"
  private_subnet_ids  = data.terraform_remote_state.network.outputs.private_subnet_ids
  node_instance_types = ["t3.large", "t3a.large"]
  node_capacity_type  = "SPOT"
  node_scaling        = { min = 2, desired = 2, max = 4 }
}

output "cluster_name" {
  value = module.eks.cluster_name
}

output "oidc_provider_arn" {
  value = module.eks.oidc_provider_arn
}
