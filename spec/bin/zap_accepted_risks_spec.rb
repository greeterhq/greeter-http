# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red test for the add-dast-zap change (capability: dast-release-gate).
#
# .zap/accepted-risks.yaml is the only place a ZAP exception can live. It ships
# as a comment followed by [], so it is a valid empty list and not an empty file.
RSpec.describe '.zap/accepted-risks.yaml' do
  let(:path) { File.expand_path('../../.zap/accepted-risks.yaml', __dir__) }

  it 'parses to an empty list and its comment names the four fields',
     requirement: 'exceptions-live-in-one-accepted-risks-file',
     scenario: 'the-accepted-risks-file-starts-empty-and-is-explained' do
    expect(File.exist?(path)).to be(true), '.zap/accepted-risks.yaml is missing'

    comment = File.readlines(path).grep(/\A\s*#/).join
    expect(YAML.safe_load_file(path)).to eq([])
    expect(comment).to include('pluginid').and include('owner').and include('reason').and include('expires')
  end
end
