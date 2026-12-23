# frozen_string_literal: true

# Reports the Lambda cold-start **Init Duration** as measured by the runtime
# itself and recorded in CloudWatch — the authoritative figure, reported
# SEPARATELY from the client-observed cold start in http_bench.rb (they measure
# different things: client cold start includes network + API Gateway + init +
# first handler run; Init Duration is only the runtime/init phase).
#
# Usage, from the repo root (needs AWS creds; region eu-west-2 unless
# AWS_REGION says otherwise). There is no default profile: --profile is passed
# only when AWS_PROFILE is set and not empty. Otherwise the AWS CLI uses its own
# credential order (environment variables, the default profile, an instance
# role), which can be an account other than the one you mean, and the report
# says "profile: default credentials". An empty AWS_PROFILE is removed from the
# environment of the aws and terraform calls. An AWS_PROFILE or AWS_REGION that
# starts with "-" or holds a control character is refused (exit 2) before any
# call, and its value is not printed.
#   bundle exec ruby perf/cloudwatch_init_duration.rb FUNCTION_NAME
#   bundle exec ruby perf/cloudwatch_init_duration.rb
#
# Without FUNCTION_NAME it runs
# `terraform -chdir=infra/terraform/greeter-http output -raw function_name`,
# which reads the state of the backend the root was initialised with (stage or
# prod), so it needs that init and credentials that can read the state. With
# neither, or with a name Lambda would not accept, it prints a usage line and
# exits 2 before any AWS call (remove-sam design.md D4).
#
# It shells out to the AWS CLI so it needs no extra gems. Read-only.

require 'json'
require 'open3'

REGION  = ENV.fetch('AWS_REGION', 'eu-west-2')
# nil when AWS_PROFILE is unset or empty: no --profile, the AWS CLI's own credentials.
PROFILE = ENV['AWS_PROFILE'].to_s.empty? ? nil : ENV.fetch('AWS_PROFILE')
# The AWS CLI reads an empty AWS_PROFILE as a profile with no name and fails, so
# the aws and terraform calls get it removed.
CALL_ENV = ENV.fetch('AWS_PROFILE', nil) == '' ? { 'AWS_PROFILE' => nil } : {}
WINDOW_MINUTES = Integer(ENV.fetch('WINDOW_MINUTES', 60))

# A value that starts with "-" could be read as an option, and a control
# character would reach the terminal in the report. Refused before any call.
UNSAFE_VALUE = /\A-|[[:cntrl:]]/
if [PROFILE, REGION].compact.any? { |value| value.match?(UNSAFE_VALUE) }
  warn 'perf/cloudwatch_init_duration.rb: AWS_PROFILE and AWS_REGION must not start with "-" ' \
       'or hold a control character'
  exit 2
end

def aws(*args)
  profile = PROFILE ? ['--profile', PROFILE] : []
  cmd = ['aws', *args, '--region', REGION, *profile, '--output', 'json']
  out, err, status = Open3.capture3(CALL_ENV, *cmd)
  raise "aws #{args.first} failed: #{err.strip}" unless status.success?

  out.empty? ? nil : JSON.parse(out)
end

# Lambda function names: 1 to 64 letters, digits, hyphens or underscores.
FUNCTION_NAME = /\A[A-Za-z0-9_-]{1,64}\z/
USAGE = 'usage: perf/cloudwatch_init_duration.rb [FUNCTION_NAME] ' \
        '(without it, the name comes from terraform -chdir=infra/terraform/greeter-http output -raw function_name)'

# The root's function_name output, or nil when terraform fails or prints nothing.
def terraform_function_name
  out, status = Open3.capture2(CALL_ENV, 'terraform', '-chdir=infra/terraform/greeter-http', 'output', '-raw',
                               'function_name')
  status.success? ? out.strip : nil
rescue SystemCallError
  nil
end

function_name = ARGV.first || terraform_function_name
unless function_name && FUNCTION_NAME.match?(function_name)
  warn USAGE
  exit 2
end
log_group = "/aws/lambda/#{function_name}"

start_ms = ((Time.now.to_i - (WINDOW_MINUTES * 60)) * 1000)

# REPORT lines carry "Init Duration: <n> ms" only for cold starts. Filter for them.
events = aws('logs', 'filter-log-events',
             '--log-group-name', log_group,
             '--start-time', start_ms.to_s,
             '--filter-pattern', 'Init Duration')

messages = (events&.fetch('events', []) || []).map { |e| e['message'].to_s }
inits = messages.filter_map do |m|
  m[/Init Duration:\s*([\d.]+)\s*ms/, 1]&.to_f
end

puts '=' * 64
puts "CloudWatch Init Duration (cold starts) — #{function_name}"
puts "window: last #{WINDOW_MINUTES} min   region: #{REGION}   profile: #{PROFILE || 'default credentials'}"
puts '=' * 64

if inits.empty?
  puts '  no cold starts recorded in the window (function stayed warm, or no'
  puts '  invocations). Trigger a cold start by deploying or waiting for the'
  puts '  execution environment to recycle, then re-run.'
else
  sorted = inits.sort
  puts format('  cold starts     : %d', sorted.length)
  puts format('  init min / max  : %.1f ms / %.1f ms', sorted.first, sorted.last)
  puts format('  init mean       : %.1f ms', sorted.sum / sorted.length)
  puts format('  init p95        : %.1f ms', sorted[(sorted.length * 0.95).ceil - 1])
end
