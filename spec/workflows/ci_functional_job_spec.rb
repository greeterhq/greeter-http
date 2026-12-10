# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for the harden-http-ci-before-wave-2 change (capability:
# live-docs-traceability). Structural checks on the `functional` job of
# .github/workflows/ci.yml. Nothing here touches the network. CI_WORKFLOW points
# the spec at another file (to prove the examples can fail).
RSpec.describe 'CI functional job hardening' do
  let(:workflow_path) do
    ENV.fetch('CI_WORKFLOW', File.expand_path('../../.github/workflows/ci.yml', __dir__))
  end
  let(:jobs) { YAML.safe_load_file(workflow_path, aliases: false).fetch('jobs') }

  # The job named "Functional Test". Raises when it is missing, so the examples
  # cannot pass by checking nothing.
  def functional_job
    job = jobs.values.find { |candidate| candidate['name'] == 'Functional Test' }
    raise 'ci.yml has no job named "Functional Test"' if job.nil?

    job
  end

  def checkout_steps(job)
    job.fetch('steps', []).select { |step| step['uses'].to_s.start_with?('actions/checkout@') }
  end

  it 'sets a 15 minute timeout on the Functional Test job',
     requirement: 'the-functional-job-has-a-timeout',
     scenario: 'functional-test-job-times-out-after-15-minutes' do
    expect(functional_job['timeout-minutes']).to eq(15)
  end

  it 'drops the checkout token in every checkout of the functional job',
     :aggregate_failures,
     requirement: 'functional-job-checkouts-do-not-persist-credentials',
     scenario: 'every-functional-checkout-drops-the-token' do
    checkouts = checkout_steps(functional_job)

    expect(checkouts).not_to be_empty
    checkouts.each do |step|
      expect(step.fetch('with', {})['persist-credentials']).to be(false)
    end
  end
end
