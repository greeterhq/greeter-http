# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for the add-slos change: the hardening decided in design.md, "Security
# considerations" (findings S1, S3, S4 and S5). They verify no OpenSpec scenario,
# so they carry no requirement tag. All are static checks of repository files.
RSpec.describe 'add-slos security hardening' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:template) { YAML.safe_load_file(File.join(root, 'infra', 'template.yaml'), aliases: true) }
  let(:cd) { YAML.safe_load_file(File.join(root, '.github', 'workflows', 'cd.yml'), aliases: true) }

  def source(relative)
    path = File.join(root, relative)
    expect(File).to exist(path), "#{relative} does not exist yet"
    File.read(path)
  end

  describe 'S5: YAML is loaded with a safe loader' do
    %w[bin/slo-export bin/slo-report].each do |relative|
      it "reads YAML in #{relative} only with safe_load" do
        text = source(relative)

        expect(text).to match(/YAML\.safe_load(?:_file)?\b/)
        expect(text).not_to match(/YAML\.(?:load|load_file|unsafe_load|unsafe_load_file)\b/)
      end
    end
  end

  describe 'S3 and S4: the k6 job pins the binary and sends no usage report' do
    let(:k6) { cd.fetch('jobs').fetch('k6') { raise 'cd.yml has no k6 job' } }

    it 'gives setup-k6-action exactly k6-version: 2.4.0' do
      setup = k6.fetch('steps').find { |s| s['uses'].to_s.start_with?('grafana/setup-k6-action@') }

      expect(setup).not_to be_nil, 'the k6 job has no setup-k6-action step'
      expect(setup.dig('with', 'k6-version')).to eq('2.4.0')
    end

    it 'sets K6_NO_USAGE_REPORT to true on the job' do
      expect(k6.fetch('env', {})['K6_NO_USAGE_REPORT']).to eq('true')
    end
  end

  describe 'S1: the backstop alarms stay in place' do
    %w[Http5xxAlarm HttpLatencyP95Alarm CanarySuccessAlarm].each do |name|
      it "keeps #{name} with PagingTopic as its alarm action" do
        resource = template.dig('Resources', name)

        expect(resource).not_to be_nil, "the template has no resource #{name}"
        expect(resource.dig('Properties', 'AlarmActions')).to eq(['PagingTopic'])
      end
    end
  end
end
