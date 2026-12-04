# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red test for the add-slos change (capability: request-telemetry).
#
# `!Ref AWS::StackName` loads as the plain string "AWS::StackName".
RSpec.describe 'stack name in infra/template.yaml' do
  let(:template) { YAML.safe_load_file(File.expand_path('../../infra/template.yaml', __dir__), aliases: true) }

  it 'sets GREETER_STACK_NAME on GreeterFunction to the reference to AWS::StackName',
     requirement: 'the-function-is-told-its-stack-name',
     scenario: 'template-sets-the-stack-name' do
    variables = template.dig('Resources', 'GreeterFunction', 'Properties', 'Environment', 'Variables')

    expect(variables['GREETER_STACK_NAME']).to eq('AWS::StackName')
  end
end
