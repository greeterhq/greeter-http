package lib.plan

import rego.v1

# Helpers of the plan policies (plan-policies design D1 to D4). The rules in
# policy/plan/*.rego read a Terraform plan as `terraform show -json` prints it:
# resource_changes[], each with an address, a mode, a type and a change that
# holds actions, after and after_unknown.

# The managed resource changes of one type whose planned `after` is an object.
# A plain delete has no `after`, so it is not checked.
checked(type) := {rc |
	some rc in input.resource_changes
	rc.mode == "managed"
	rc.type == type
	is_object(rc.change.after)
}

# is_unknown(change, path): is the value at `path` (a list of keys and indexes
# into `after`) unknown after apply? It is when after_unknown holds `true` at the
# path or at any prefix of it.
is_unknown(change, path) if {
	unknown := object.get(change, "after_unknown", {})
	some i in numbers.range(1, count(path))
	walk(unknown, [array.slice(path, 0, i), true])
}

# The denial message: the rule id and the address, nothing else. Each character
# outside printable ASCII in the address becomes a question mark, so a message
# cannot hold a newline or an escape character.
message(id, rc) := sprintf("%s: %s", [id, printable(rc.address)])

printable(text) := regex.replace(text, `[^ -~]`, "?")

# The statements of a parsed policy document, as a list. One statement written
# as an object is a one-element list; anything else that is not a list is none.
statements(doc) := [doc.Statement] if is_object(doc.Statement)

statements(doc) := doc.Statement if is_array(doc.Statement)

statements(doc) := [] if {
	not is_object(object.get(doc, "Statement", null))
	not is_array(object.get(doc, "Statement", null))
}

# A string is a one-element list, a list stays a list, any other value is none.
as_list(value) := [value] if is_string(value)

as_list(value) := value if is_array(value)

as_list(value) := [] if {
	not is_string(value)
	not is_array(value)
}

# block_off(change, name): the block list `name` (point_in_time_recovery,
# server_side_encryption) is known to be absent, empty or not enabled. A block
# that is unknown, or of another type, is not off.
block_off(change, name) if {
	not is_unknown(change, [name])
	object.get(change.after, name, null) in {null, []}
}

block_off(change, name) if {
	not is_unknown(change, [name, 0, "enabled"])
	value := object.get(change.after, name, null)
	is_array(value)
	count(value) > 0
	object.get(value[0], "enabled", null) != true
}
