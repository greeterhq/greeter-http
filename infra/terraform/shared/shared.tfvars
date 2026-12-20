# The shared root's values (design.md D2). The prod CD role and the SLO report
# role are the live values in ../inventory/shared.json; the stage CD role,
# the drift role (detect-drift design.md D1) and the plan role (plan-on-pull-request design.md D1)
# are the decided new roles; each function role ARN is from
# ../inventory/greeter-http-<env>.json. The prod CD role keeps its live name,
# description and policy name, and trusts only the prod environment.
# No secret, token or email address belongs in this file.

region            = "eu-west-2"
account_id        = "757721680185"
oidc_provider_arn = "arn:aws:iam::757721680185:oidc-provider/token.actions.githubusercontent.com"

cd_prod_role_name         = "greeter-http-cd-deploy"
cd_prod_description       = "OIDC deploy role for greeterhq/greeter-http CD"
cd_prod_policy_name       = "greeter-http-cd-deploy"
cd_prod_subjects          = ["repo:greeterhq@343557488/greeter-http@1411751625:environment:prod"]
cd_prod_function_role_arn = "arn:aws:iam::757721680185:role/greeter-http-prod-GreeterFunctionRole-GVo2ITsadOWG"

cd_stage_role_name         = "greeter-http-cd-stage"
cd_stage_description       = "OIDC deploy role for greeterhq/greeter-http CD (stage)"
cd_stage_policy_name       = "greeter-http-cd-stage"
cd_stage_subjects          = ["repo:greeterhq@343557488/greeter-http@1411751625:environment:stage"]
cd_stage_function_role_arn = "arn:aws:iam::757721680185:role/greeter-http-stage-GreeterFunctionRole-VAQlHTiDOMTL"

drift_role_name   = "greeter-http-drift"
drift_description = "Read-only drift detection for greeterhq/greeter-http"
drift_policy_name = "greeter-http-drift"
drift_subjects    = ["repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/main"]

plan_role_name   = "greeter-http-plan"
plan_description = "Read-only plan on pull request for greeterhq/greeter-http"
plan_policy_name = "greeter-http-plan"
plan_subjects    = ["repo:greeterhq@343557488/greeter-http@1411751625:pull_request"]

slo_report_role_name   = "greeter-http-slo-report"
slo_report_policy_name = "greeter-http-slo-report"
slo_report_subjects    = ["repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/main"]
