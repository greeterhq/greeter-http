package main

import data.lib.plan
import rego.v1

# CloudWatch log group rules (plan-policies design D1).

# log-group-retention: the retention is a positive number of days. A retention of
# 0 or none means the logs never expire.
deny contains plan.message("log-group-retention", rc) if {
	some rc in plan.checked("aws_cloudwatch_log_group")
	not plan.is_unknown(rc.change, ["retention_in_days"])
	not positive(object.get(rc.change.after, "retention_in_days", null))
}

positive(value) if {
	is_number(value)
	value > 0
}

# log-group-kms-key: the log group names a KMS key.
deny contains plan.message("log-group-kms-key", rc) if {
	some rc in plan.checked("aws_cloudwatch_log_group")
	not plan.is_unknown(rc.change, ["kms_key_id"])
	object.get(rc.change.after, "kms_key_id", null) in {null, ""}
}
