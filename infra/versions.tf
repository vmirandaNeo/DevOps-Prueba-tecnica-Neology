terraform {
  required_version = ">= 1.7.4, < 2.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.100.0"
    }
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      Project     = "parking"
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}
