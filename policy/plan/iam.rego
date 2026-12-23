package main

import data.lib.plan
import rego.v1

# IAM rules (plan-policies design D4). Identity policies are read from five
# carriers; trust policies (assume_role_policy) and resource policies such as a
# KMS key policy are not read.

# The only actions that may be allowed on Resource "*", in lower case. Each is
# one the root uses today; see design.md, "The IAM allowlist", for the reason
# each needs "*".
allowlist := {
	"xray:puttracesegments", # no resource type
	"xray:putspans", # no resource type
	"xray:putspansforindexing", # permission-only, no resource type
	"s3:listallmybuckets", # no resource type
	"cloudwatch:putmetricdata", # the only resource type, dataset, is not required
}

# The managed policies that must not be attached.
admin_arns := {
	"arn:aws:iam::aws:policy/AdministratorAccess",
	"arn:aws:iam::aws:policy/PowerUserAccess",
	"arn:aws:iam::aws:policy/IAMFullAccess",
}

identity_policy_types := {"aws_iam_policy", "aws_iam_role_policy", "aws_iam_user_policy", "aws_iam_group_policy"}

attachment_types := {
	"aws_iam_role_policy_attachment",
	"aws_iam_user_policy_attachment",
	"aws_iam_group_policy_attachment",
	"aws_iam_policy_attachment",
}

# Every policy document that is known and a string: the `policy` of four
# resource types and each `inline_policy` block of a role.
documents contains {"rc": rc, "text": rc.change.after.policy} if {
	some type in identity_policy_types
	some rc in plan.checked(type)
	is_string(rc.change.after.policy)
	not plan.is_unknown(rc.change, ["policy"])
}

documents contains {"rc": rc, "text": block.policy} if {
	some rc in plan.checked("aws_iam_role")
	some i, block in object.get(rc.change.after, "inline_policy", [])
	is_string(block.policy)
	not plan.is_unknown(rc.change, ["inline_policy", i, "policy"])
}

# Each statement of each document. A document that is not JSON, or has no
# statement list, gives none, so nothing is denied for it.
statement_pairs contains {"rc": d.rc, "statement": statement} if {
	some d in documents
	some statement in plan.statements(json.unmarshal(d.text))
	is_object(statement)
}

# A statement counts as an Allow unless its Effect is exactly "Deny".
allows(statement) if object.get(statement, "Effect", null) != "Deny"

# iam-wildcard-resource: Resource "*" only for an allowlisted action.
deny contains plan.message("iam-wildcard-resource", pair.rc) if {
	some pair in statement_pairs
	allows(pair.statement)
	"*" in plan.as_list(object.get(pair.statement, "Resource", null))
	some action in plan.as_list(object.get(pair.statement, "Action", null))
	is_string(action)
	not lower(action) in allowlist
}

# iam-broad-resource: a broad Resource string only for an allowlisted action
# (plan-policy-follow-ups design.md D1). One message per resource, however many
# statements or ARNs are broad. A Resource or Action that is not a string, and a
# statement with no Action or no Resource, give no denial. Exactly "*" is not
# broad here: iam-wildcard-resource denies it.
deny contains plan.message("iam-broad-resource", pair.rc) if {
	some pair in statement_pairs
	allows(pair.statement)
	some resource in plan.as_list(object.get(pair.statement, "Resource", null))
	is_string(resource)
	broad_resource(resource)
	some action in plan.as_list(object.get(pair.statement, "Action", null))
	is_string(action)
	not lower(action) in allowlist
}

# Services whose resource part is a name, not a type/name path.
specific_services := {"s3", "sns", "sqs", "execute-api"}

has_wildcard(text) if regex.match(`[*?]`, text)

# A Resource is broad when, split on ":", one of these shapes holds. "tail" is
# the parts from the sixth on, joined with ":".
# (a) it is not exactly "*", has a wildcard and has fewer than six parts.
broad_resource(resource) if {
	resource != "*"
	has_wildcard(resource)
	count(split(resource, ":")) < 6
}

# (b) the service (third part) holds a wildcard.
broad_resource(resource) if has_wildcard(split(resource, ":")[2])

# (c) the service is s3, sns, sqs or execute-api and the tail starts with a
# wildcard.
broad_resource(resource) if {
	parts := split(resource, ":")
	count(parts) >= 6
	parts[2] in specific_services
	regex.match(`^[*?]`, concat(":", array.slice(parts, 5, count(parts))))
}

# (d) any other service, and the tail, after one optional leading "/", has a
# wildcard in its first segment (up to the first ":" or "/").
broad_resource(resource) if {
	parts := split(resource, ":")
	count(parts) >= 6
	not parts[2] in specific_services
	tail := trim_prefix(concat(":", array.slice(parts, 5, count(parts))), "/")
	regex.match(`^[^:/]*[*?]`, tail)
}

# (d) or the tail has a wildcard right after that segment and its separator,
# with one more optional "/" between.
broad_resource(resource) if {
	parts := split(resource, ":")
	count(parts) >= 6
	not parts[2] in specific_services
	tail := trim_prefix(concat(":", array.slice(parts, 5, count(parts))), "/")
	regex.match(`^[^:/]*[:/]/?[*?]`, tail)
}

# iam-not-action-or-resource: no Allow uses NotAction or NotResource.
deny contains plan.message("iam-not-action-or-resource", pair.rc) if {
	some pair in statement_pairs
	allows(pair.statement)
	has_not_element(pair.statement)
}

has_not_element(statement) if object.get(statement, "NotAction", null) != null

has_not_element(statement) if object.get(statement, "NotResource", null) != null

# iam-admin-managed-policy: none of the three admin managed policies is
# attached. The whole ARN must match, and an unknown policy_arn passes.
deny contains plan.message("iam-admin-managed-policy", rc) if {
	some type in attachment_types
	some rc in plan.checked(type)
	not plan.is_unknown(rc.change, ["policy_arn"])
	object.get(rc.change.after, "policy_arn", null) in admin_arns
}
