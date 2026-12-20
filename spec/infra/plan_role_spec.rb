# frozen_string_literal: true

require 'spec_helper'

# Red tests for the plan-on-pull-request change (capability: shared-iam-roles).
#
# Static reads of infra/terraform/shared for the plan role (design.md D1, D2):
# module "plan_role" reads policies/drift.json through var.drift_policy_file,
# with no copy of the policy and no plan_policy_file variable, and its ARN is
# an output. Nothing here needs Terraform or AWS.
RSpec.describe 'Plan role in infra/terraform/shared' do
  let(:tf_root) { File.expand_path('../../infra/terraform/shared', __dir__) }

  def read(name)
    path = File.join(tf_root, name)
    expect(File.exist?(path)).to be(true), "infra/terraform/shared/#{name} is missing"
    File.read(path)
  end

  # [header, body] of every top-level block "<type> ... {" up to its matching "}".
  def blocks(text, type)
    text.to_enum(:scan, /^#{type}\b[^{\n]*\{/).map do
      match = Regexp.last_match
      [match[0], text[match.end(0)...closing(text, match.end(0))]]
    end
  end

  def closing(text, start)
    depth = 1
    index = start
    while depth.positive? && index < text.length
      depth += { '{' => 1, '}' => -1 }.fetch(text[index], 0)
      index += 1
    end
    index - 1
  end

  def attribute(body, name) = body[/^\s*#{name}\s*=\s*(.+?)\s*$/, 1]

  it 'gives module plan_role the drift policy file and keeps no copy of it',
     requirement: 'the-plan-role-reads-like-the-drift-role-and-trusts-only-pull-requests-of-this-repository',
     scenario: 'the-plan-role-uses-the-drift-policy-file-and-no-copy' do
    plan_role = blocks(read('main.tf'), 'module').find { |header, _body| header.include?('"plan_role"') }
    expect(plan_role).not_to be_nil, 'main.tf has no module "plan_role"'

    expect(attribute(plan_role.last, 'policy_json')).to eq('file("${path.module}/${var.drift_policy_file}")')
    expect(read('variables.tf')).not_to match(/variable\s+"plan_policy_file"/)
    expect(Dir.children(File.join(tf_root, 'policies')).sort)
      .to eq(%w[README.md cd-deploy-prod.json cd-deploy-stage.json drift.json slo-report.json])
  end

  it 'outputs the plan role ARN and tells the user to set AWS_PLAN_ROLE_ARN',
     requirement: 'the-plan-role-reads-like-the-drift-role-and-trusts-only-pull-requests-of-this-repository',
     scenario: 'the-plan-role-arn-is-an-output' do
    outputs = blocks(read('outputs.tf'), 'output').to_h { |header, body| [header[/output\s+"([^"]+)"/, 1], body] }
    expect(outputs).to have_key('plan_role_arn')

    expect(attribute(outputs['plan_role_arn'], 'value')).to eq('module.plan_role.role_arn')
    expect(attribute(outputs['plan_role_arn'], 'description')).to include('AWS_PLAN_ROLE_ARN')
  end
end
