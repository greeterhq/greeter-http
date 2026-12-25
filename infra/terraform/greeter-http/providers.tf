# The two resource tags every taggable resource carries are set once, here,
# because the observability module has no tags input. The CD roles may write
# only these two tag keys and cannot remove a tag, so a third key needs the CD
# policies applied first. allowed_account_ids stops a plan or apply made with
# credentials for any other account.
locals {
  default_tags = {
    Service     = "greeter-http"
    Environment = var.environment
  }
}

provider "aws" {
  region              = var.region
  allowed_account_ids = [var.account_id]

  default_tags {
    tags = local.default_tags
  }
}
