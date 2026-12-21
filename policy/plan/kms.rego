package main

import data.lib.plan
import rego.v1

# KMS key rule (plan-policies design D1).

# kms-key-rotation: key rotation is on. The key policy is not read.
deny contains plan.message("kms-key-rotation", rc) if {
	some rc in plan.checked("aws_kms_key")
	not plan.is_unknown(rc.change, ["enable_key_rotation"])
	object.get(rc.change.after, "enable_key_rotation", null) != true
}
