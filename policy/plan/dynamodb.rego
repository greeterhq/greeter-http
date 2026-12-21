package main

import data.lib.plan
import rego.v1

# DynamoDB table rules (plan-policies design D1). Each denies only a known value:
# an attribute that is unknown after apply passes.

# dynamodb-deletion-protection: deletion protection is on.
deny contains plan.message("dynamodb-deletion-protection", rc) if {
	some rc in plan.checked("aws_dynamodb_table")
	not plan.is_unknown(rc.change, ["deletion_protection_enabled"])
	object.get(rc.change.after, "deletion_protection_enabled", null) != true
}

# dynamodb-point-in-time-recovery: point-in-time recovery is enabled.
deny contains plan.message("dynamodb-point-in-time-recovery", rc) if {
	some rc in plan.checked("aws_dynamodb_table")
	plan.block_off(rc.change, "point_in_time_recovery")
}

# dynamodb-sse-enabled: server-side encryption is enabled. A kms_key_arn is
# optional: the AWS-managed key aws/dynamodb is KMS encryption too.
deny contains plan.message("dynamodb-sse-enabled", rc) if {
	some rc in plan.checked("aws_dynamodb_table")
	plan.block_off(rc.change, "server_side_encryption")
}
