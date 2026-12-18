# Partial S3 backend configuration for the shared root:
#   terraform -chdir=infra/terraform/shared init -reconfigure -backend-config=backend/shared.hcl
# The bucket was created with the AWS CLI (docs/adr/0004-terraform-replaces-sam.md).
# Locking uses an S3 lock file; there is no DynamoDB lock table. No CD role can
# read or write this key (design.md D4).
bucket       = "greeterhq-tfstate-757721680185-eu-west-2"
key          = "greeter-http/shared.tfstate"
region       = "eu-west-2"
encrypt      = true
use_lockfile = true
