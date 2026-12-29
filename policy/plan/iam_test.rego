package iam_test

import data.main
import rego.v1

# Unit tests of policy/plan/iam.rego: iam-wildcard-resource,
# iam-not-action-or-resource, iam-admin-managed-policy and iam-broad-resource
# (plan-policies design D4; plan-policy-follow-ups design D1 for the last).
# The rules that read statements read five carriers of an identity policy.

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

# --- the namespace condition (adopt-infra-modules-v0-2-0) ------------------------
# Scenario "PutMetricData on Resource star needs a namespace condition" of the
# plan-policies requirement "Plan policies in policy/plan deny unsafe table, key,
# log group and IAM settings", and the scenario "Only an action off the allowlist
# makes a broad Resource a denial".

namespace_condition(value) := {"StringEquals": {"cloudwatch:namespace": value}}

with_condition(action, resource, condition) := object.union(allow(action, resource), {"Condition": condition})

# Each passes: a string, a list, an extra key, an extra operator.
passing_conditions := [
	namespace_condition("CloudWatchSynthetics"),
	namespace_condition("Custom/App"),
	namespace_condition(["CloudWatchSynthetics", "Custom/App"]),
	{"StringEquals": {"cloudwatch:namespace": "CloudWatchSynthetics", "aws:RequestedRegion": "eu-west-2"}},
	{
		"StringEquals": {"cloudwatch:namespace": "CloudWatchSynthetics"},
		"StringLike": {"aws:UserAgent": "example*"},
	},
]

# Each is denied: an empty or malformed value, another operator, another key, a
# Condition that is not an object.
denied_conditions := [
	namespace_condition(""),
	namespace_condition([]),
	namespace_condition(["Custom/App", ""]),
	namespace_condition(["Custom/App", 5]),
	namespace_condition(5),
	namespace_condition(null),
	{"StringLike": {"cloudwatch:namespace": "CloudWatchSynthetics"}},
	{"StringEqualsIgnoreCase": {"cloudwatch:namespace": "CloudWatchSynthetics"}},
	{"StringEqualsIfExists": {"cloudwatch:namespace": "CloudWatchSynthetics"}},
	{"StringEquals": {"aws:RequestedRegion": "CloudWatchSynthetics"}},
	{"StringEquals": "CloudWatchSynthetics"},
	{},
	"CloudWatchSynthetics",
	["CloudWatchSynthetics"],
	null,
]

ok_condition := namespace_condition("CloudWatchSynthetics")

put_metric_data := "cloudwatch:PutMetricData"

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

test_each_of_the_four_allowlisted_actions_passes_on_a_wildcard if {
	every action in ["xray:PutTraceSegments", "xray:PutSpans", "xray:PutSpansForIndexing", "s3:ListAllMyBuckets"] {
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

# --- iam-wildcard-resource: PutMetricData needs the namespace condition ----------

test_putmetricdata_with_a_namespace_condition_passes_on_every_carrier if {
	every condition in passing_conditions {
		every kind in kinds {
			policy := doc([with_condition(put_metric_data, "*", condition)])
			count(main.deny) == 0 with input as plan_of(kind, policy)
		}
	}
}

test_putmetricdata_in_another_letter_case_with_the_condition_passes if {
	every action in ["CLOUDWATCH:putmetricdata", "cloudwatch:putmetricdata"] {
		every kind in kinds {
			policy := doc([with_condition(action, "*", ok_condition)])
			count(main.deny) == 0 with input as plan_of(kind, policy)
		}
	}
}

test_putmetricdata_in_a_list_with_listallmybuckets_and_the_condition_passes if {
	every kind in kinds {
		policy := doc([with_condition(["s3:ListAllMyBuckets", put_metric_data], "*", ok_condition)])
		count(main.deny) == 0 with input as plan_of(kind, policy)
	}
}

test_putmetricdata_with_no_condition_is_denied_on_every_carrier if {
	every kind in kinds {
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, doc([allow(put_metric_data, "*")]))
	}
}

test_putmetricdata_with_a_denied_condition_is_denied_on_every_carrier if {
	every condition in denied_conditions {
		every kind in kinds {
			policy := doc([with_condition(put_metric_data, "*", condition)])
			main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, policy)
		}
	}
}

test_putmetricdata_in_another_letter_case_without_the_condition_is_denied if {
	every action in ["CLOUDWATCH:putmetricdata", "cloudwatch:putmetricdata"] {
		every kind in kinds {
			main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, doc([allow(action, "*")]))
		}
	}
}

test_putmetricdata_in_a_list_with_listallmybuckets_without_the_condition_is_denied if {
	every kind in kinds {
		policy := doc([allow(["s3:ListAllMyBuckets", put_metric_data], "*")])
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, policy)
	}
}

test_two_putmetricdata_statements_one_without_the_condition_give_one_message if {
	every kind in kinds {
		with_it := with_condition(put_metric_data, "*", ok_condition)
		without_it := allow(put_metric_data, "*")
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, doc([with_it, without_it]))
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, doc([without_it, with_it]))
	}
}

test_cloudwatch_star_with_the_namespace_condition_is_denied if {
	every action in ["cloudwatch:*", "cloudwatch:PutMetric*", ["cloudwatch:PutMetricData", "cloudwatch:*"]] {
		every kind in kinds {
			policy := doc([with_condition(action, "*", ok_condition)])
			main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, policy)
		}
	}
}

test_the_condition_does_not_excuse_another_action_in_the_statement if {
	every kind in kinds {
		policy := doc([with_condition([put_metric_data, "s3:GetObject"], "*", ok_condition)])
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, policy)
	}
}

test_a_deny_statement_for_putmetricdata_on_a_wildcard_passes if {
	every kind in kinds {
		policy := doc([{"Effect": "Deny", "Action": put_metric_data, "Resource": "*"}])
		count(main.deny) == 0 with input as plan_of(kind, policy)
	}
}

test_the_wildcard_denial_message_holds_no_condition_and_no_namespace if {
	policy := doc([with_condition(put_metric_data, "*", namespace_condition(""))])
	denied := denied_with("role_policy", policy)
	denied == {message("iam-wildcard-resource")}
	every text in denied {
		not contains(text, "namespace")
		not contains(text, "Condition")
	}
}

# --- iam-broad-resource: PutMetricData needs the namespace condition -------------

test_putmetricdata_with_a_namespace_condition_on_a_broad_resource_passes if {
	every resource in ["arn:*", "arn:aws:s3:::*"] {
		every condition in passing_conditions {
			every kind in kinds {
				policy := doc([with_condition(put_metric_data, resource, condition)])
				count(main.deny) == 0 with input as plan_of(kind, policy)
			}
		}
	}
}

test_putmetricdata_without_a_valid_condition_on_a_broad_resource_is_denied if {
	every resource in ["arn:*", "arn:aws:s3:::*"] {
		every kind in kinds {
			main.deny == {message("iam-broad-resource")} with input as plan_of(kind, doc([allow(put_metric_data, resource)]))
			every condition in denied_conditions {
				policy := doc([with_condition(put_metric_data, resource, condition)])
				main.deny == {message("iam-broad-resource")} with input as plan_of(kind, policy)
			}
		}
	}
}

test_putmetricdata_with_two_statements_on_a_broad_resource_one_without_the_condition_gives_one_message if {
	every kind in kinds {
		with_it := with_condition(put_metric_data, "arn:*", ok_condition)
		without_it := allow(put_metric_data, "arn:*")
		main.deny == {message("iam-broad-resource")} with input as plan_of(kind, doc([with_it, without_it]))
	}
}

test_cloudwatch_star_with_the_namespace_condition_on_a_broad_resource_is_denied if {
	every kind in kinds {
		policy := doc([with_condition("cloudwatch:*", "arn:*", ok_condition)])
		main.deny == {message("iam-broad-resource")} with input as plan_of(kind, policy)
	}
}

test_putmetricdata_without_the_condition_on_star_and_a_broad_resource_gives_both_denials if {
	every kind in kinds {
		policy := doc([allow(put_metric_data, ["*", "arn:*"])])
		main.deny == {message("iam-wildcard-resource"), message("iam-broad-resource")} with input as plan_of(kind, policy)
	}
}

test_putmetricdata_with_the_condition_on_star_and_a_broad_resource_gives_no_denial if {
	every kind in kinds {
		policy := doc([with_condition(put_metric_data, ["*", "arn:*"], ok_condition)])
		count(main.deny) == 0 with input as plan_of(kind, policy)
	}
}

test_the_four_actions_and_the_conditioned_putmetricdata_on_a_broad_resource_pass if {
	actions := ["xray:PutTraceSegments", "xray:PutSpans", "xray:PutSpansForIndexing", "s3:ListAllMyBuckets"]
	every kind in kinds {
		policy := doc([allow(actions, "arn:*"), with_condition(put_metric_data, "arn:*", ok_condition)])
		count(main.deny) == 0 with input as plan_of(kind, policy)
	}
}

# --- iam-broad-resource ----------------------------------------------------------
# Scenarios of the requirement "A broad Resource is denied for an action off the
# allowlist" (openspec/changes/plan-policy-follow-ups/specs/plan-policies).

broad_message := message("iam-broad-resource")

broad_resources := [
	"**",
	"?",
	"arn:*",
	"arn:aws:*",
	"arn:aws:dynamodb:eu-west-2:*",
	"arn:aws:*:eu-west-2:111111111111:table/example",
	"arn:aws:dyna*:eu-west-2:111111111111:table/example",
	"arn:aws:s3:::*",
	"arn:aws:s3:::*/x",
	"arn:aws:sns:eu-west-2:111111111111:*",
	"arn:aws:sqs:eu-west-2:111111111111:*",
	"arn:aws:execute-api:eu-west-2:111111111111:*",
	"arn:aws:dynamodb:eu-west-2:111111111111:table/*",
	"arn:aws:lambda:eu-west-2:111111111111:function*",
	"arn:aws:logs:eu-west-2:111111111111:log-group:*",
	"arn:aws:logs:eu-west-2:111111111111:log-group:/*",
	"arn:aws:kms:eu-west-2:111111111111:key/*",
	"arn:aws:iam::111111111111:role/*",
	"arn:aws:apigateway:eu-west-2::/apis/*",
]

named_resources := [
	"arn:aws:s3:::example-bucket",
	"arn:aws:s3:::example-bucket/*",
	"arn:aws:s3:::greeter-*",
	"arn:aws:logs:eu-west-2:111111111111:log-group:/aws/lambda/cwsyn-*",
	"arn:aws:dynamodb:eu-west-2:111111111111:table/example",
	"arn:aws:dynamodb:eu-west-2:111111111111:table/example/index/*",
	"arn:aws:apigateway:eu-west-2::/apis/abc123/*",
	"arn:aws:sns:eu-west-2:111111111111:topic:*",
	"arn:aws:kms:eu-west-2:111111111111:key/example",
	"arn:aws:sqs:eu-west-2:111111111111:example-*",
	"arn:aws:execute-api:eu-west-2:111111111111:abc123/*",
]

denied_with(kind, policy) := denied if denied := main.deny with input as plan_of(kind, policy)

test_a_broad_resource_is_denied_for_an_action_off_the_allowlist_on_every_carrier if {
	every resource in broad_resources {
		every kind in kinds {
			main.deny == {broad_message} with input as plan_of(kind, doc([allow("s3:GetObject", resource)]))
		}
	}
}

test_a_broad_resource_in_a_list_is_denied if {
	every resource in broad_resources {
		every kind in kinds {
			policy := doc([allow("s3:GetObject", [resource, "arn:aws:s3:::example-bucket"])])
			main.deny == {broad_message} with input as plan_of(kind, policy)
		}
	}
}

test_one_action_off_the_allowlist_in_a_list_makes_a_broad_resource_a_denial if {
	every resource in broad_resources {
		every kind in kinds {
			policy := doc([allow(["xray:PutSpans", "s3:GetObject"], resource)])
			main.deny == {broad_message} with input as plan_of(kind, policy)
		}
	}
}

test_an_effect_that_is_not_exactly_deny_counts_as_an_allow_for_a_broad_resource if {
	every effect in ["allow", "Alow"] {
		every kind in kinds {
			policy := doc([{"Effect": effect, "Action": "s3:GetObject", "Resource": "arn:aws:s3:::*"}])
			main.deny == {broad_message} with input as plan_of(kind, policy)
		}
	}
}

test_a_missing_effect_counts_as_an_allow_for_a_broad_resource if {
	every kind in kinds {
		policy := doc([{"Action": "s3:GetObject", "Resource": "arn:aws:s3:::*"}])
		main.deny == {broad_message} with input as plan_of(kind, policy)
	}
}

test_a_statement_that_is_one_object_is_read_for_a_broad_resource if {
	every kind in kinds {
		policy := json.marshal({"Version": "2012-10-17", "Statement": allow("s3:GetObject", "arn:aws:s3:::*")})
		main.deny == {broad_message} with input as plan_of(kind, policy)
	}
}

test_a_deny_statement_on_a_broad_resource_passes if {
	every kind in kinds {
		policy := doc([{"Effect": "Deny", "Action": "s3:GetObject", "Resource": "arn:aws:s3:::*"}])
		count(main.deny) == 0 with input as plan_of(kind, policy)
	}
}

test_a_named_resource_is_not_a_broad_resource if {
	every resource in named_resources {
		every kind in kinds {
			denied := denied_with(kind, doc([allow("s3:GetObject", resource)]))
			not denied[broad_message]
		}
	}
}

test_a_named_resource_passes_every_rule if {
	every resource in named_resources {
		count(main.deny) == 0 with input as plan_of("role_policy", doc([allow("s3:GetObject", resource)]))
	}
}

test_resource_star_gives_only_the_wildcard_denial if {
	every kind in kinds {
		main.deny == {message("iam-wildcard-resource")} with input as plan_of(kind, doc([allow("s3:GetObject", "*")]))
	}
}

test_a_wildcard_only_in_the_partition_region_or_account_of_a_named_resource_passes if {
	every resource in [
		"arn:aws:dynamodb:*:*:table/example",
		"arn:aws:dynamodb:eu-west-2:*:table/example",
		"arn:*:s3:::example-bucket",
	] {
		every kind in kinds {
			count(main.deny) == 0 with input as plan_of(kind, doc([allow("s3:GetObject", resource)]))
		}
	}
}

test_an_allowlisted_action_on_a_broad_resource_passes if {
	every kind in kinds {
		count(main.deny) == 0 with input as plan_of(kind, doc([allow("xray:PutSpans", "arn:*")]))
	}
}

test_the_four_allowlisted_actions_in_one_list_on_a_broad_resource_pass if {
	actions := ["xray:PutTraceSegments", "xray:PutSpans", "xray:PutSpansForIndexing", "s3:ListAllMyBuckets"]
	every kind in kinds {
		count(main.deny) == 0 with input as plan_of(kind, doc([allow(actions, "arn:*")]))
	}
}

test_a_notaction_statement_on_a_broad_resource_gives_no_broad_denial if {
	every kind in kinds {
		policy := doc([{"Effect": "Allow", "NotAction": "iam:*", "Resource": "arn:*"}])
		denied := denied_with(kind, policy)
		not denied[broad_message]
	}
}

test_an_action_that_is_a_number_on_a_broad_resource_gives_no_denial if {
	every kind in kinds {
		count(main.deny) == 0 with input as plan_of(kind, doc([allow(5, "arn:*")]))
	}
}

test_a_broad_resource_next_to_star_gives_both_denials if {
	every kind in kinds {
		policy := doc([allow("s3:GetObject", ["*", "arn:*"])])
		main.deny == {message("iam-wildcard-resource"), broad_message} with input as plan_of(kind, policy)
	}
}

test_many_broad_statements_and_arns_give_one_message if {
	every kind in kinds {
		policy := doc([
			allow("s3:GetObject", "arn:*"),
			allow("kms:Decrypt", "arn:aws:s3:::*"),
			allow("s3:GetObject", ["arn:*", "**", "arn:aws:s3:::*"]),
		])
		main.deny == {broad_message} with input as plan_of(kind, policy)
	}
}

test_the_broad_message_holds_no_resource_and_no_action if {
	policy := doc([allow("s3:GetObject", ["arn:*", "**", "arn:aws:s3:::*"])])
	denied := denied_with("role_policy", policy)
	denied == {broad_message}
	every text in denied {
		not contains(text, "arn:")
		not contains(text, "s3:")
	}
}

# The function policy (unchanged since v0.1.0) and the canary policy of
# greeter-infra-modules at 6377b585b18405b632073899bdedde424a66c958 (v0.2.0),
# as modules/observability/main.tf writes them: ListAllMyBuckets alone, then
# PutMetricData alone under the namespace condition.
function_statements := [
	allow(["dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:UpdateItem"], "arn:aws:dynamodb:eu-west-2:111111111111:table/example"),
	allow("kms:Decrypt", "arn:aws:kms:eu-west-2:111111111111:key/example"),
	allow(["xray:PutTraceSegments", "xray:PutSpans", "xray:PutSpansForIndexing"], "*"),
]

canary_statements := [
	allow(["s3:PutObject", "s3:GetObject", "s3:GetBucketLocation"], ["arn:aws:s3:::example-bucket", "arn:aws:s3:::example-bucket/*"]),
	allow(["s3:ListAllMyBuckets"], "*"),
	with_condition(["cloudwatch:PutMetricData"], "*", namespace_condition("CloudWatchSynthetics")),
	allow(
		["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"],
		"arn:aws:logs:eu-west-2:111111111111:log-group:/aws/lambda/cwsyn-*",
	),
	allow(["kms:GenerateDataKey", "kms:Decrypt"], "arn:aws:kms:eu-west-2:111111111111:key/example"),
]

test_the_policies_of_the_pinned_modules_pass if {
	plan := {"resource_changes": [
		carried("role_policy", "module.api.aws_iam_role_policy.function", doc(function_statements), {}, ["no-op"]),
		carried("role_policy", "module.observability.aws_iam_role_policy.canary", doc(canary_statements), {}, ["no-op"]),
	]}
	count(main.deny) == 0 with input as plan
}

# --- iam-broad-resource: only a known document is judged -------------------------

broad_statement := allow("s3:GetObject", "arn:aws:s3:::*")

test_an_unknown_policy_with_a_broad_resource_gives_no_denial if {
	every kind in kinds {
		plan := {"resource_changes": [carried(kind, address, null, unknown_policy(kind), ["create"])]}
		count(main.deny) == 0 with input as plan
	}
}

test_a_policy_that_is_not_json_gives_no_broad_denial if {
	every kind in kinds {
		count(main.deny) == 0 with input as plan_of(kind, "{not json \"Resource\": \"arn:*\"")
	}
}

test_a_resource_that_is_a_number_gives_no_denial if {
	every kind in kinds {
		count(main.deny) == 0 with input as plan_of(kind, doc([allow("s3:GetObject", 5)]))
	}
}

test_a_resource_list_of_a_null_and_a_number_gives_no_denial if {
	every kind in kinds {
		count(main.deny) == 0 with input as plan_of(kind, doc([allow("s3:GetObject", [null, 5])]))
	}
}

test_a_broad_resource_in_a_trust_policy_is_not_read if {
	role := resource_change(
		"aws_iam_role",
		"module.t.aws_iam_role.trust",
		{"name": "r", "assume_role_policy": doc([broad_statement]), "inline_policy": []},
		{},
		["no-op"],
	)
	count(main.deny) == 0 with input as {"resource_changes": [role]}
}

test_a_broad_resource_in_a_key_policy_is_not_read if {
	key := resource_change(
		"aws_kms_key",
		"module.t.aws_kms_key.this",
		{"enable_key_rotation": true, "policy": doc([broad_statement])},
		{},
		["no-op"],
	)
	count(main.deny) == 0 with input as {"resource_changes": [key]}
}

test_a_deleted_policy_with_a_broad_resource_is_not_checked if {
	plan := {"resource_changes": [{
		"address": address,
		"mode": "managed",
		"type": "aws_iam_role_policy",
		"change": {"actions": ["delete"], "before": {"policy": doc([broad_statement])}, "after": null, "after_unknown": {}},
	}]}
	count(main.deny) == 0 with input as plan
}

test_created_updated_and_replaced_policies_with_a_broad_resource_are_checked if {
	every actions in [["create"], ["update"], ["delete", "create"]] {
		plan := {"resource_changes": [carried("role_policy", address, doc([broad_statement]), {}, actions)]}
		main.deny == {broad_message} with input as plan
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
