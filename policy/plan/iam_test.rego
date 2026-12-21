package iam_test

import data.main
import rego.v1

# Unit tests of policy/plan/iam.rego: iam-wildcard-resource,
# iam-not-action-or-resource and iam-admin-managed-policy (plan-policies design
# D4). The first two rules read five carriers of an identity policy.

address := "module.t.aws_iam_x.this"

trust := json.marshal({"Version": "2012-10-17", "Statement": [{
	"Effect": "Allow",
	"Principal": {"Service": "lambda.amazonaws.com"},
	"Action": "sts:AssumeRole",
}]})

kinds := ["role_policy", "iam_policy", "user_policy", "group_policy", "inline_policy"]

resource_change(type, addr, after, unknown, actions) := {
	"address": addr,
	"mode": "managed",
	"type": type,
	"change": {"actions": actions, "after": after, "after_unknown": unknown},
}

carried(kind, addr, policy, unknown, actions) := resource_change("aws_iam_role_policy", addr, {"name": "p", "role": "r", "policy": policy}, unknown, actions) if kind == "role_policy"

carried(kind, addr, policy, unknown, actions) := resource_change("aws_iam_policy", addr, {"name": "p", "policy": policy}, unknown, actions) if kind == "iam_policy"

carried(kind, addr, policy, unknown, actions) := resource_change("aws_iam_user_policy", addr, {"name": "p", "user": "u", "policy": policy}, unknown, actions) if kind == "user_policy"

carried(kind, addr, policy, unknown, actions) := resource_change("aws_iam_group_policy", addr, {"name": "p", "group": "g", "policy": policy}, unknown, actions) if kind == "group_policy"

carried(kind, addr, policy, unknown, actions) := resource_change(
	"aws_iam_role",
	addr,
	{"name": "r", "assume_role_policy": trust, "inline_policy": [{"name": "p", "policy": policy}]},
	unknown,
	actions,
) if kind == "inline_policy"

unknown_policy(kind) := {"inline_policy": [{"policy": true}]} if kind == "inline_policy"

unknown_policy(kind) := {"policy": true} if kind != "inline_policy"

plan_of(kind, policy) := {"resource_changes": [carried(kind, address, policy, {}, ["no-op"])]}

doc(statements) := json.marshal({"Version": "2012-10-17", "Statement": statements})

allow(action, resource) := {"Effect": "Allow", "Action": action, "Resource": resource}

message(id) := sprintf("%s: %s", [id, address])

# --- iam-wildcard-resource: denied -----------------------------------------------

test_a_wildcard_on_an_action_off_the_allowlist_is_denied_on_every_carrier if {
	every kind in kinds {
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, doc([allow("s3:GetObject", "*")]))
	}
}

test_an_action_of_star_on_a_wildcard_is_denied if {
	every kind in kinds {
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, doc([allow("*", "*")]))
	}
}

test_one_action_off_the_allowlist_in_a_list_is_denied if {
	every kind in kinds {
		policy := doc([allow(["xray:PutSpans", "s3:GetObject"], "*")])
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, policy)
	}
}

test_a_wildcard_inside_a_resource_list_is_denied if {
	every kind in kinds {
		policy := doc([allow("s3:GetObject", ["arn:aws:s3:::example", "*"])])
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, policy)
	}
}

test_a_statement_that_is_one_object_is_read_like_a_list if {
	every kind in kinds {
		policy := json.marshal({"Version": "2012-10-17", "Statement": allow("s3:GetObject", "*")})
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, policy)
	}
}

test_an_effect_in_lower_case_counts_as_an_allow if {
	every kind in kinds {
		policy := doc([{"Effect": "allow", "Action": "s3:GetObject", "Resource": "*"}])
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, policy)
	}
}

test_a_misspelled_effect_counts_as_an_allow if {
	every kind in kinds {
		policy := doc([{"Effect": "Alow", "Action": "s3:GetObject", "Resource": "*"}])
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, policy)
	}
}

test_a_missing_effect_counts_as_an_allow if {
	every kind in kinds {
		policy := doc([{"Action": "s3:GetObject", "Resource": "*"}])
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, policy)
	}
}

test_two_failing_statements_give_one_message if {
	every kind in kinds {
		policy := doc([allow("s3:GetObject", "*"), allow("kms:*", "*")])
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, policy)
	}
}

# --- iam-wildcard-resource: passes -----------------------------------------------

test_the_three_xray_actions_on_a_wildcard_pass_on_every_carrier if {
	every kind in kinds {
		policy := doc([allow(["xray:PutTraceSegments", "xray:PutSpans", "xray:PutSpansForIndexing"], "*")])
		count(main.deny) == 0 with input as plan_of(kind, policy)
	}
}

test_an_action_is_matched_without_regard_to_letter_case if {
	every kind in kinds {
		count(main.deny) == 0 with input as plan_of(kind, doc([allow("XRAY:putspans", "*")]))
	}
}

test_a_deny_statement_on_a_wildcard_passes if {
	every kind in kinds {
		policy := doc([{"Effect": "Deny", "Action": "s3:GetObject", "Resource": "*"}])
		count(main.deny) == 0 with input as plan_of(kind, policy)
	}
}

test_an_allow_on_a_specific_arn_passes_for_any_action if {
	every kind in kinds {
		count(main.deny) == 0 with input as plan_of(kind, doc([allow("s3:*", "arn:aws:s3:::example")]))
	}
}

test_each_of_the_five_allowlisted_actions_passes_on_a_wildcard if {
	every action in ["xray:PutTraceSegments", "xray:PutSpans", "xray:PutSpansForIndexing", "s3:ListAllMyBuckets", "cloudwatch:PutMetricData"] {
		every kind in kinds {
			count(main.deny) == 0 with input as plan_of(kind, doc([allow(action, "*")]))
		}
	}
}

test_each_of_five_other_actions_is_denied_on_a_wildcard if {
	every action in ["xray:PutTelemetryRecords", "s3:ListBucket", "cloudwatch:PutMetricAlarm", "logs:*", "kms:*"] {
		every kind in kinds {
			main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, doc([allow(action, "*")]))
		}
	}
}

# --- iam-not-action-or-resource --------------------------------------------------

test_an_allow_with_notaction_is_denied_on_every_carrier if {
	every kind in kinds {
		policy := doc([{"Effect": "Allow", "NotAction": "iam:*", "Resource": "arn:aws:s3:::example"}])
		main.deny == {message("iam-not-action-or-resource")} with input as plan_of(kind, policy)
	}
}

test_an_allow_with_notresource_is_denied_on_every_carrier if {
	every kind in kinds {
		policy := doc([{"Effect": "Allow", "Action": "s3:GetObject", "NotResource": "arn:aws:s3:::secret"}])
		main.deny == {message("iam-not-action-or-resource")} with input as plan_of(kind, policy)
	}
}

test_a_deny_with_notaction_passes if {
	every kind in kinds {
		policy := doc([{"Effect": "Deny", "NotAction": "iam:*", "Resource": "arn:aws:s3:::example"}])
		count(main.deny) == 0 with input as plan_of(kind, policy)
	}
}

test_two_statements_with_not_elements_give_one_message if {
	every kind in kinds {
		policy := doc([
			{"Effect": "Allow", "NotAction": "iam:*", "Resource": "arn:aws:s3:::example"},
			{"Effect": "Allow", "Action": "s3:GetObject", "NotResource": "arn:aws:s3:::secret"},
		])
		main.deny == {message("iam-not-action-or-resource")} with input as plan_of(kind, policy)
	}
}

# --- unknown values, other policies and actions ----------------------------------

test_an_unknown_policy_passes_on_every_carrier if {
	every kind in kinds {
		plan := {"resource_changes": [carried(kind, address, null, unknown_policy(kind), ["create"])]}
		count(main.deny) == 0 with input as plan
	}
}

test_trust_policies_and_key_policies_are_not_read if {
	role := resource_change(
		"aws_iam_role",
		"module.t.aws_iam_role.trust",
		{"name": "r", "assume_role_policy": doc([{"Effect": "Allow", "Principal": "*", "NotAction": "iam:*", "Resource": "*"}]), "inline_policy": []},
		{},
		["no-op"],
	)
	key := resource_change(
		"aws_kms_key",
		"module.t.aws_kms_key.this",
		{"enable_key_rotation": true, "policy": doc([allow("kms:*", "*")])},
		{},
		["no-op"],
	)
	count(main.deny) == 0 with input as {"resource_changes": [role, key]}
}

test_a_deleted_policy_is_not_checked if {
	plan := {"resource_changes": [{
		"address": address,
		"mode": "managed",
		"type": "aws_iam_role_policy",
		"change": {"actions": ["delete"], "before": {"policy": doc([allow("s3:GetObject", "*")])}, "after": null, "after_unknown": {}},
	}]}
	count(main.deny) == 0 with input as plan
}

test_created_updated_and_replaced_policies_are_checked if {
	policy := doc([allow("s3:GetObject", "*")])
	every actions in [["create"], ["update"], ["delete", "create"]] {
		plan := {"resource_changes": [carried("role_policy", address, policy, {}, actions)]}
		main.deny == {message("iam-wildcard-resource")} with input as plan
	}
}

# --- values of the wrong type raise no error and give no denial ------------------

test_a_policy_that_is_a_number_gives_no_denial if {
	every kind in kinds {
		count(main.deny) == 0 with input as plan_of(kind, 5)
	}
}

test_a_policy_that_is_not_json_gives_no_denial if {
	every kind in kinds {
		count(main.deny) == 0 with input as plan_of(kind, "{not json")
	}
}

test_a_statement_that_is_a_string_gives_no_denial if {
	every kind in kinds {
		policy := json.marshal({"Version": "2012-10-17", "Statement": "Allow"})
		count(main.deny) == 0 with input as plan_of(kind, policy)
	}
}

test_an_action_that_is_a_number_gives_no_denial if {
	every kind in kinds {
		count(main.deny) == 0 with input as plan_of(kind, doc([allow(5, "*")]))
	}
}

# --- iam-admin-managed-policy ----------------------------------------------------

attachment_types := [
	"aws_iam_role_policy_attachment",
	"aws_iam_user_policy_attachment",
	"aws_iam_group_policy_attachment",
	"aws_iam_policy_attachment",
]

admin_arns := [
	"arn:aws:iam::aws:policy/AdministratorAccess",
	"arn:aws:iam::aws:policy/PowerUserAccess",
	"arn:aws:iam::aws:policy/IAMFullAccess",
]

attachment_plan(type, arn, unknown, actions) := {"resource_changes": [resource_change(type, address, {"policy_arn": arn}, unknown, actions)]}

test_each_admin_policy_is_denied_on_each_attachment_type if {
	every type in attachment_types {
		every arn in admin_arns {
			main.deny == {message("iam-admin-managed-policy")} with input as attachment_plan(type, arn, {}, ["no-op"])
		}
	}
}

test_other_managed_policies_pass_on_each_attachment_type if {
	every type in attachment_types {
		every arn in [
			"arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole",
			"arn:aws:iam::aws:policy/AWSXrayWriteOnlyAccess",
			"arn:aws:iam::aws:policy/ReadOnlyAccess",
			"arn:aws:iam::aws:policy/AdministratorAccess-Amplify",
			"arn:aws:iam::111111111111:policy/AdministratorAccess",
		] {
			count(main.deny) == 0 with input as attachment_plan(type, arn, {}, ["no-op"])
		}
	}
}

test_a_null_policy_arn_passes if {
	every type in attachment_types {
		count(main.deny) == 0 with input as attachment_plan(type, null, {}, ["no-op"])
	}
}

test_an_unknown_policy_arn_passes if {
	every type in attachment_types {
		count(main.deny) == 0 with input as attachment_plan(type, null, {"policy_arn": true}, ["create"])
	}
}

test_a_deleted_attachment_is_not_checked if {
	plan := {"resource_changes": [{
		"address": address,
		"mode": "managed",
		"type": "aws_iam_role_policy_attachment",
		"change": {"actions": ["delete"], "before": {"policy_arn": "arn:aws:iam::aws:policy/AdministratorAccess"}, "after": null, "after_unknown": {}},
	}]}
	count(main.deny) == 0 with input as plan
}

test_created_updated_and_replaced_attachments_are_checked if {
	every actions in [["create"], ["update"], ["delete", "create"]] {
		main.deny == {message("iam-admin-managed-policy")} with input as attachment_plan("aws_iam_role_policy_attachment", "arn:aws:iam::aws:policy/IAMFullAccess", {}, actions)
	}
}

test_a_policy_arn_that_is_a_number_gives_no_denial if {
	every type in attachment_types {
		count(main.deny) == 0 with input as attachment_plan(type, 5, {}, ["no-op"])
	}
}

test_the_message_names_a_keyed_address_as_printed if {
	keyed := "module.api.aws_iam_role_policy_attachment.managed[\"arn:aws:iam::aws:policy/AdministratorAccess\"]"
	plan := {"resource_changes": [resource_change(
		"aws_iam_role_policy_attachment",
		keyed,
		{"policy_arn": "arn:aws:iam::aws:policy/AdministratorAccess"},
		{},
		["no-op"],
	)]}
	main.deny == {sprintf("iam-admin-managed-policy: %s", [keyed])} with input as plan
}
