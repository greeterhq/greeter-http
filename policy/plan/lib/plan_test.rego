package lib.plan_test

import data.lib.plan
import rego.v1

# Unit tests of the helpers in policy/plan/lib/plan.rego (plan-policies design
# D2 to D4). The rules call these helpers; the rule tests build plans by hand.

# --- is_unknown(change, path): is the value at path unknown after apply? ------

test_a_value_marked_true_is_unknown if {
	plan.is_unknown({"after_unknown": {"retention_in_days": true}}, ["retention_in_days"])
}

test_a_path_below_an_unknown_value_is_unknown if {
	plan.is_unknown(
		{"after_unknown": {"point_in_time_recovery": true}},
		["point_in_time_recovery", 0, "enabled"],
	)
}

test_a_nested_block_attribute_marked_true_is_unknown if {
	plan.is_unknown(
		{"after_unknown": {"server_side_encryption": [{"enabled": true}]}},
		["server_side_encryption", 0, "enabled"],
	)
}

test_a_value_marked_false_is_known if {
	not plan.is_unknown({"after_unknown": {"retention_in_days": false}}, ["retention_in_days"])
}

test_a_path_missing_from_after_unknown_is_known if {
	not plan.is_unknown({"after_unknown": {}}, ["retention_in_days"])
}

test_a_change_without_after_unknown_is_known if {
	not plan.is_unknown({}, ["retention_in_days"])
}

test_a_known_null_is_known if {
	not plan.is_unknown({"after": {"kms_key_id": null}, "after_unknown": {}}, ["kms_key_id"])
}

test_an_unknown_sibling_does_not_make_a_value_unknown if {
	not plan.is_unknown(
		{"after_unknown": {"server_side_encryption": [{"kms_key_arn": true}]}},
		["server_side_encryption", 0, "enabled"],
	)
}

# --- printable(text): each character outside printable ASCII becomes ? ---------

test_printable_keeps_printable_ascii if {
	plan.printable("module.api.aws_cloudwatch_log_group.this[\"a b\"]") == "module.api.aws_cloudwatch_log_group.this[\"a b\"]"
}

test_printable_replaces_a_newline if {
	plan.printable("a\nb") == "a?b"
}

test_printable_replaces_an_escape_character if {
	plan.printable("a\u001bb") == "a?b"
}

test_printable_replaces_a_non_ascii_letter if {
	plan.printable("caf\u00e9") == "caf?"
}

# --- statements(document): the statements of a parsed policy, as a list --------

test_a_statement_that_is_one_object_becomes_a_list if {
	plan.statements({"Statement": {"Effect": "Allow"}}) == [{"Effect": "Allow"}]
}

test_a_statement_list_stays_a_list if {
	plan.statements({"Statement": [{"Effect": "Allow"}, {"Effect": "Deny"}]}) == [{"Effect": "Allow"}, {"Effect": "Deny"}]
}

test_a_statement_that_is_a_string_gives_no_statements if {
	plan.statements({"Statement": "Allow"}) == []
}

test_a_document_without_statement_gives_no_statements if {
	plan.statements({"Version": "2012-10-17"}) == []
}

# --- as_list(value): a string becomes a one-element list, a list stays ---------

test_a_string_becomes_a_one_element_list if {
	plan.as_list("s3:GetObject") == ["s3:GetObject"]
}

test_a_list_stays_a_list if {
	plan.as_list(["a", "b"]) == ["a", "b"]
}

test_a_number_gives_an_empty_list if {
	plan.as_list(5) == []
}

test_null_gives_an_empty_list if {
	plan.as_list(null) == []
}

test_an_object_gives_an_empty_list if {
	plan.as_list({"a": 1}) == []
}
