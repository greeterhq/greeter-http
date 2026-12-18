terraform {
  required_version = "~> 1.17"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0, < 7.0"
    }
  }

  # Partial configuration: the bucket, key and locking come from
  # backend/shared.hcl at init (terraform init -backend-config=backend/shared.hcl).
  backend "s3" {}
}
