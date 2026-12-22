terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = ">= 2.4"
    }
  }

  backend "s3" {
    key          = "dev/cost/terraform.tfstate"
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
      Component   = "cost"
      Repository  = "aws-platform-reference"
    }
  }
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "ap-south-1"
}

variable "monthly_budget_usd" {
  description = "Monthly budget for the dev account, in USD."
  type        = number
}

variable "alert_emails" {
  description = "Addresses that receive budget alerts."
  type        = list(string)
}

module "cost_guardrails" {
  source = "../../../modules/cost_guardrails"

  name               = "platform-dev"
  monthly_budget_usd = var.monthly_budget_usd
  alert_emails       = var.alert_emails
  lambda_source_dir  = "${path.module}/../../../../lambda/offhours_scheduler"
}

output "budget_alert_topic_arn" {
  value = module.cost_guardrails.budget_alert_topic_arn
}

output "scheduler_function_name" {
  value = module.cost_guardrails.scheduler_function_name
}
