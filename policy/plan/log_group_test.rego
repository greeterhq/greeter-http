package log_group_test

import data.main
import rego.v1

# Unit tests of policy/plan/log_group.rego: log-group-retention and
# log-group-kms-key.

address := "module.api.aws_cloudwatch_log_group.access"

key_arn := "arn:aws:kms:eu-west-2:111111111111:key/example"

good := {"retention_in_days": 14, "kms_key_id": key_arn}

group_plan(after, unknown, actions) := {"resource_changes": [{
	"address": address,
	"mode": "managed",
	"type": "aws_cloudwatch_log_group",
	"change": {"actions": actions, "after": after, "after_unknown": unknown},
}]}

retention_message := sprintf("log-group-retention: %s", [address])

key_message := sprintf("log-group-kms-key: %s", [address])

test_a_log_group_with_retention_and_a_key_passes if {
	count(main.deny) == 0 with input as group_plan(good, {}, ["no-op"])
}

# --- log-group-retention -------------------------------------------------------

test_null_retention_is_denied if {
	after := object.union(good, {"retention_in_days": null})
	main.deny == {retention_message} with input as group_plan(after, {}, ["no-op"])
}

test_zero_retention_is_denied if {
	after := object.union(good, {"retention_in_days": 0})
	main.deny == {retention_message} with input as group_plan(after, {}, ["no-op"])
}

test_negative_retention_is_denied if {
	after := object.union(good, {"retention_in_days": -1})
	main.deny == {retention_message} with input as group_plan(after, {}, ["no-op"])
}

test_a_missing_retention_attribute_is_denied if {
	after := object.remove(good, ["retention_in_days"])
	main.deny == {retention_message} with input as group_plan(after, {}, ["no-op"])
}

test_an_unknown_retention_passes if {
	after := object.union(good, {"retention_in_days": null})
	count(main.deny) == 0 with input as group_plan(after, {"retention_in_days": true}, ["create"])
}

# --- log-group-kms-key ---------------------------------------------------------

test_a_null_key_is_denied if {
	after := object.union(good, {"kms_key_id": null})
	main.deny == {key_message} with input as group_plan(after, {}, ["no-op"])
}

test_an_empty_key_is_denied if {
	after := object.union(good, {"kms_key_id": ""})
	main.deny == {key_message} with input as group_plan(after, {}, ["no-op"])
}

test_a_missing_key_attribute_is_denied if {
	after := object.remove(good, ["kms_key_id"])
	main.deny == {key_message} with input as group_plan(after, {}, ["no-op"])
}

test_an_unknown_key_passes if {
	after := object.union(good, {"kms_key_id": null})
	count(main.deny) == 0 with input as group_plan(after, {"kms_key_id": true}, ["create"])
}

# --- both, and a known bad value next to an unknown one ------------------------

test_a_group_without_retention_or_key_has_two_denials if {
	after := {"retention_in_days": 0, "kms_key_id": null}
	main.deny == {retention_message, key_message} with input as group_plan(after, {}, ["no-op"])
}

test_a_known_bad_retention_is_denied_next_to_an_unknown_key if {
	after := {"retention_in_days": 0, "kms_key_id": null}
	main.deny == {retention_message} with input as group_plan(after, {"kms_key_id": true}, ["create"])
}

# --- which actions are read ----------------------------------------------------

test_a_deleted_group_is_not_checked if {
	plan := {"resource_changes": [{
		"address": address,
		"mode": "managed",
		"type": "aws_cloudwatch_log_group",
		"change": {"actions": ["delete"], "before": {"retention_in_days": 0}, "after": null, "after_unknown": {}},
	}]}
	count(main.deny) == 0 with input as plan
}

test_created_updated_and_replaced_groups_are_checked if {
	after := object.union(good, {"retention_in_days": 0})
	every actions in [["create"], ["update"], ["delete", "create"]] {
		main.deny == {retention_message} with input as group_plan(after, {}, actions)
	}
}
