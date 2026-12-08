# frozen_string_literal: true

require 'spec_helper'
require 'open3'

# Runs the real bundle-audit against a fixture lockfile and a fixture advisory
# database, with no network: the database directory already exists and
# --update is not passed, so bundler-audit never downloads or pulls.
#
# Fixture advisory: gems/rack/CVE-2019-16782.yml, copied unchanged from
# rubysec/ruby-advisory-db. It lists patched_versions "~> 1.6.12" and
# ">= 2.0.8" and no unaffected_versions. The fixture lockfile pins rack 2.0.7:
# 2.0.7 is not ~> 1.6.12 (a different major series) and is below 2.0.8, and
# there is no unaffected range to cover it, so the advisory applies.
# ADVISORY_FIXTURE points the spec at another fixture directory (to prove it can fail).
RSpec.describe 'bundle-audit advisory scan' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:fixture) { ENV.fetch('ADVISORY_FIXTURE', File.join(root, 'spec', 'fixtures', 'advisory')) }

  it 'fails on a lockfile with a known advisory and names the gem, version and advisory',
     :aggregate_failures,
     requirement: 'ci-fails-on-a-known-advisory',
     scenario: 'advisory-in-the-lockfile-fails-and-is-named' do
    expect(Dir.exist?(File.join(fixture, 'db', 'gems', 'rack'))).to be(true)

    output, status = Open3.capture2e('bundle', 'exec', 'bundle-audit', 'check', fixture,
                                     '--gemfile-lock', 'Gemfile.lock',
                                     '--database', File.join(fixture, 'db'),
                                     chdir: root)

    expect(status.success?).to be(false)
    expect(output).to include('Name: rack', 'Version: 2.0.7', 'CVE: CVE-2019-16782')
    expect(output).not_to match(/Download|Updating/)
  end
end
