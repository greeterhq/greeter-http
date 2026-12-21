package kms_test

import data.main
import rego.v1

# Unit tests of policy/plan/kms.rego: kms-key-rotation.

address := "module.kms_key.aws_kms_key.this"

key_plan(after, unknown, actions) := {"resource_changes": [{
	"address": address,
	"mode": "managed",
	"type": "aws_kms_key",
	"change": {"actions": actions, "after": after, "after_unknown": unknown},
}]}

message := sprintf("kms-key-rotation: %s", [address])

test_a_key_with_rotation_passes if {
	count(main.deny) == 0 with input as key_plan({"enable_key_rotation": true}, {}, ["no-op"])
}

test_a_key_without_rotation_is_denied if {
	main.deny == {message} with input as key_plan({"enable_key_rotation": false}, {}, ["no-op"])
}

test_a_key_with_null_rotation_is_denied if {
	main.deny == {message} with input as key_plan({"enable_key_rotation": null}, {}, ["no-op"])
}

test_a_key_without_the_rotation_attribute_is_denied if {
	main.deny == {message} with input as key_plan({}, {}, ["no-op"])
}

test_an_unknown_rotation_passes if {
	count(main.deny) == 0 with input as key_plan({"enable_key_rotation": null}, {"enable_key_rotation": true}, ["create"])
}

test_a_deleted_key_is_not_checked if {
	plan := {"resource_changes": [{
		"address": address,
		"mode": "managed",
		"type": "aws_kms_key",
		"change": {"actions": ["delete"], "before": {"enable_key_rotation": false}, "after": null, "after_unknown": {}},
	}]}
	count(main.deny) == 0 with input as plan
}

test_a_replaced_key_is_checked if {
	main.deny == {message} with input as key_plan({"enable_key_rotation": false}, {}, ["delete", "create"])
}

test_the_key_policy_is_not_read if {
	after := {
		"enable_key_rotation": true,
		"policy": "{\"Statement\":[{\"Effect\":\"Allow\",\"Action\":\"kms:*\",\"Resource\":\"*\"}]}",
	}
	count(main.deny) == 0 with input as key_plan(after, {}, ["no-op"])
}
