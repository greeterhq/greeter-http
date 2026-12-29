---
inclusion: always
---

# Terraform in greeter-http (Wave 2 Card 7)

- Never run aws, terraform plan, terraform apply, terraform import, terraform state or any command that reaches AWS. The user runs them. You may run terraform fmt, terraform init -backend=false, terraform validate, terraform test, tflint, checkov and conftest.
- Live values and import ids come only from infra/terraform/inventory/*.json. Do not guess a live value; if the inventory lacks one, say so.
- Adoption creates nothing and destroys nothing. Every live resource is adopted with an import block. Never use the terraform import command.
- Modules come from git::https://github.com/greeterhq/greeter-infra-modules.git//modules/<name>?ref=${local.module_ref}, where module_ref in the root's locals is the commit of tag v0.2.0, 6377b585b18405b632073899bdedde424a66c958. Read them in ../greeter-infra-modules at tag v0.2.0 (git -C ../greeter-infra-modules show v0.2.0:modules/<name>/variables.tf). Do not change the modules from this repo.
- Terraform tests live in infra/terraform/<root>/tests/ and are protected by the test guard like spec/ and features/.
- No email address, secret or token goes into any file.
