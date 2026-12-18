# No default_tags: they would add tags to the adopted roles and turn the import
# into a change. allowed_account_ids stops a plan or apply made with
# credentials for any other account.
provider "aws" {
  region              = var.region
  allowed_account_ids = [var.account_id]
}
