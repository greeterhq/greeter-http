# The modules are linted in greeter-infra-modules; this lints the root only.
config {
  call_module_type = "none"
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# Pinned to the version greeter-infra-modules uses, as in the service root.
plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
