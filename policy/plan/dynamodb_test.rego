package dynamodb_test

import data.main
import rego.v1

# Unit tests of policy/plan/dynamodb.rego: dynamodb-deletion-protection,
# dynamodb-point-in-time-recovery and dynamodb-sse-enabled (plan-policies design
# D1 to D3).

address := "module.counter.aws_dynamodb_table.this"

key_arn := "arn:aws:kms:eu-west-2:111111111111:key/example"

protected := {
	"deletion_protection_enabled": true,
	"point_in_time_recovery": [{"enabled": true}],
	"server_side_encryption": [{"enabled": true}],
}

table_plan(after, unknown) := {"resource_changes": [{
	"address": address,
	"mode": "managed",
	"type": "aws_dynamodb_table",
	"change": {"actions": ["no-op"], "after": after, "after_unknown": unknown},
}]}

message(id) := sprintf("%s: %s", [id, address])

# --- a table with all three protections passes ---------------------------------

test_a_protected_table_passes if {
	count(main.deny) == 0 with input as table_plan(protected, {})
}

test_a_kms_key_arn_is_optional_when_it_is_empty if {
	after := object.union(protected, {"server_side_encryption": [{"enabled": true, "kms_key_arn": ""}]})
	count(main.deny) == 0 with input as table_plan(after, {})
}

test_a_kms_key_arn_is_optional_when_it_is_set if {
	after := object.union(protected, {"server_side_encryption": [{"enabled": true, "kms_key_arn": key_arn}]})
	count(main.deny) == 0 with input as table_plan(after, {})
}

# --- dynamodb-deletion-protection ----------------------------------------------

test_deletion_protection_false_is_denied if {
	after := object.union(protected, {"deletion_protection_enabled": false})
	main.deny == {message("dynamodb-deletion-protection")} with input as table_plan(after, {})
}

test_deletion_protection_null_is_denied if {
	after := object.union(protected, {"deletion_protection_enabled": null})
	main.deny == {message("dynamodb-deletion-protection")} with input as table_plan(after, {})
}

test_an_unknown_deletion_protection_passes if {
	after := object.union(protected, {"deletion_protection_enabled": null})
	count(main.deny) == 0 with input as table_plan(after, {"deletion_protection_enabled": true})
}

# --- dynamodb-point-in-time-recovery -------------------------------------------

test_a_missing_recovery_block_is_denied if {
	after := object.remove(protected, ["point_in_time_recovery"])
	main.deny == {message("dynamodb-point-in-time-recovery")} with input as table_plan(after, {})
}

test_an_empty_recovery_block_list_is_denied if {
	after := object.union(protected, {"point_in_time_recovery": []})
	main.deny == {message("dynamodb-point-in-time-recovery")} with input as table_plan(after, {})
}

test_a_disabled_recovery_block_is_denied if {
	after := object.union(protected, {"point_in_time_recovery": [{"enabled": false}]})
	main.deny == {message("dynamodb-point-in-time-recovery")} with input as table_plan(after, {})
}

test_an_unknown_recovery_block_passes if {
	after := object.union(protected, {"point_in_time_recovery": []})
	count(main.deny) == 0 with input as table_plan(after, {"point_in_time_recovery": true})
}

test_an_unknown_recovery_enabled_passes if {
	after := object.union(protected, {"point_in_time_recovery": [{"enabled": null}]})
	count(main.deny) == 0 with input as table_plan(after, {"point_in_time_recovery": [{"enabled": true}]})
}

# --- dynamodb-sse-enabled ------------------------------------------------------

test_a_missing_encryption_block_is_denied if {
	after := object.remove(protected, ["server_side_encryption"])
	main.deny == {message("dynamodb-sse-enabled")} with input as table_plan(after, {})
}

test_an_empty_encryption_block_list_is_denied if {
	after := object.union(protected, {"server_side_encryption": []})
	main.deny == {message("dynamodb-sse-enabled")} with input as table_plan(after, {})
}

test_a_disabled_encryption_block_is_denied if {
	after := object.union(protected, {"server_side_encryption": [{"enabled": false}]})
	main.deny == {message("dynamodb-sse-enabled")} with input as table_plan(after, {})
}

test_an_unknown_encryption_block_passes if {
	after := object.union(protected, {"server_side_encryption": []})
	count(main.deny) == 0 with input as table_plan(after, {"server_side_encryption": true})
}

test_an_unknown_encryption_enabled_passes if {
	after := object.union(protected, {"server_side_encryption": [{"enabled": null}]})
	count(main.deny) == 0 with input as table_plan(after, {"server_side_encryption": [{"enabled": true}]})
}

# --- all three at once, and a known bad value next to an unknown one -----------

test_a_table_that_breaks_all_three_has_three_denials if {
	after := {
		"deletion_protection_enabled": false,
		"point_in_time_recovery": [],
		"server_side_encryption": [],
	}
	main.deny == {
		message("dynamodb-deletion-protection"),
		message("dynamodb-point-in-time-recovery"),
		message("dynamodb-sse-enabled"),
	} with input as table_plan(after, {})
}

test_a_known_bad_value_is_denied_next_to_an_unknown_one if {
	after := object.union(protected, {"deletion_protection_enabled": false, "point_in_time_recovery": []})
	main.deny == {message("dynamodb-deletion-protection")} with input as table_plan(after, {"point_in_time_recovery": true})
}

# --- which resources and actions are read --------------------------------------

test_a_deleted_table_is_not_checked if {
	broken := {"deletion_protection_enabled": false, "point_in_time_recovery": [], "server_side_encryption": []}
	plan := {"resource_changes": [{
		"address": address,
		"mode": "managed",
		"type": "aws_dynamodb_table",
		"change": {"actions": ["delete"], "before": broken, "after": null, "after_unknown": {}},
	}]}
	count(main.deny) == 0 with input as plan
}

test_a_table_that_is_created_is_checked if {
	broken := object.union(protected, {"deletion_protection_enabled": false})
	plan := {"resource_changes": [{
		"address": address,
		"mode": "managed",
		"type": "aws_dynamodb_table",
		"change": {"actions": ["create"], "before": null, "after": broken, "after_unknown": {}},
	}]}
	main.deny == {message("dynamodb-deletion-protection")} with input as plan
}

# --- values of the wrong type raise no error and give no denial ----------------

test_a_recovery_block_that_is_a_string_gives_no_denial if {
	after := object.union(protected, {"point_in_time_recovery": "enabled"})
	count(main.deny) == 0 with input as table_plan(after, {})
}

test_an_encryption_block_that_is_a_string_gives_no_denial if {
	after := object.union(protected, {"server_side_encryption": "enabled"})
	count(main.deny) == 0 with input as table_plan(after, {})
}
