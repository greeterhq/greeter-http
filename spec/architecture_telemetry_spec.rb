# frozen_string_literal: true

require 'spec_helper'

# Red tests for the add-opentelemetry change (capability: request-telemetry).
# Static checks over lib/, like spec/architecture_spec.rb. The CONCRETE_ADAPTERS
# list in that spec also names the two telemetry adapters.
RSpec.describe 'telemetry architecture boundaries' do
  let(:lib_dir) { File.expand_path('../lib', __dir__) }
  let(:ruby_files) { Dir.glob(File.join(lib_dir, '**', '*.rb')) }

  def relative(path)
    path.sub("#{lib_dir}/", '')
  end

  def files_matching(pattern)
    ruby_files.select { |path| File.read(path).match?(pattern) }.map { |path| relative(path) }
  end

  it 'names the concrete telemetry adapters only in app.rb, outside the adapters directory',
     requirement: 'telemetry-is-an-outbound-port-with-interchangeable-adapters',
     scenario: 'application-code-does-not-name-concrete-telemetry-adapters' do
    pattern = /\b(InMemoryTelemetry|OpenTelemetryTelemetry)\b/
    outside_adapters = files_matching(pattern).reject { |rel| rel.start_with?('greeter_http/adapters/') }

    expect(outside_adapters).to eq(['greeter_http/app.rb'])
    expect(File.read(File.join(lib_dir, 'greeter_http/app.rb'))).to match(/\bOpenTelemetryTelemetry\b/)
  end

  it 'never calls invocation from the application layer and only LambdaHandler calls it in lib',
     requirement: 'telemetry-is-an-outbound-port-with-interchangeable-adapters',
     scenario: 'application-layer-never-calls-invocation' do
    # A call has a receiver (`x.invocation`); definitions and comments do not count.
    code_lines = ->(path) { File.readlines(path).reject { |line| line.lstrip.start_with?('#') } }
    caller_paths = ruby_files.select { |path| code_lines.call(path).any? { |line| line.match?(/\.invocation\b/) } }
    callers = caller_paths.map { |path| relative(path) }

    expect(callers.grep(%r{\Agreeter_http/application/})).to be_empty
    expect(callers).to eq(['greeter_http/adapters/lambda_handler.rb'])
  end

  it 'keeps the port and the application layer free of both adapter names' do
    guarded = ruby_files.select do |path|
      relative(path).start_with?('greeter_http/application/', 'greeter_http/ports/')
    end

    offenders = guarded.select { |path| File.read(path).match?(/\b(InMemoryTelemetry|OpenTelemetryTelemetry)\b/) }
    expect(offenders).to be_empty
    expect(File).to exist(File.join(lib_dir, 'greeter_http/ports/telemetry.rb'))
  end
end
