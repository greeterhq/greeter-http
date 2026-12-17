# Partial S3 backend configuration for stage:
#   terraform -chdir=infra/terraform/greeter-http init -reconfigure -backend-config=backend/stage.hcl
# The bucket was created with the AWS CLI (docs/adr/0004-terraform-replaces-sam.md).
# Locking uses an S3 lock file; there is no DynamoDB lock table.
bucket       = "greeterhq-tfstate-757721680185-eu-west-2"
key          = "greeter-http/stage.tfstate"
region       = "eu-west-2"
encrypt      = true
use_lockfile = true
