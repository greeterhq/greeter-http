# frozen_string_literal: true

require 'spec_helper'
require 'pact/rspec'
require_relative '../pact_helper'
require_relative '../../support/greeter_pact'

# Verifies every consumer pact for provider greeter-http from the Pact Broker:
#
#   bundle exec rspec -t pact spec/pact/consumers
#
# Needs PACT_BROKER_BASE_URL (https://) and PACT_BROKER_TOKEN. Pacts are
# selected with mainBranch, deployedOrReleased and matchingBranch, pending pacts
# enabled. The provider version is PACT_PROVIDER_VERSION (else the git sha) and
# the branch PACT_PROVIDER_BRANCH (else the current branch). Results are
# published only when PACT_PUBLISH_VERIFICATION_RESULTS=true, which CI sets only
# for a push to main.
#
# The provider is the real Rack app with an in-memory counter; nothing here
# touches AWS. The behaviour is tested against local fixtures in
# local_verification_spec.rb and safe_endpoints_spec.rb.
# http_pact_provider defines the group's one example, which RuboCop cannot see.
RSpec.describe 'greeter-http consumer pacts from the broker', :pact do # rubocop:disable RSpec/EmptyExampleGroup
  before { GreeterPact.check_broker_url!(ENV.fetch('PACT_BROKER_BASE_URL', '')) }

  http_pact_provider GreeterPact::PROVIDER, opts: GreeterPact.broker_opts
end
