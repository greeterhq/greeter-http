# frozen_string_literal: true

source 'https://rubygems.org'

# No `ruby` version directive here: the Lambda ruby3.3 managed runtime provides
# the interpreter (currently a 3.3.x patch), and an exact pin here fails
# bundler's version check inside that runtime. The Ruby 3.3 family is pinned by
# the deploy runtime and local tooling, not by a Gemfile directive.

# Domain core and ports, extracted into a standalone gem.
# Published at https://rubygems.org/gems/greeter-core
gem 'greeter-core', '~> 0.1'

gem 'aws-sdk-dynamodb', '~> 1'
gem 'rack', '~> 3' # HTTP app the Lambda handler drives

group :development, :test do
  gem 'benchmark-ips'                   # micro-benchmarks
  gem 'brakeman', require: false        # static security analysis
  gem 'bundler-audit', require: false   # dependency CVE audit
  gem 'cucumber', '~> 12.0'
  gem 'rack-test'
  gem 'rackup', '~> 2.1'                # `rackup` CLI for local dev server (Rack 3 split-out)
  gem 'rspec', '~> 3.13'
  gem 'rubocop', require: false
  gem 'rubocop-rspec', require: false
  gem 'simplecov', require: false
  gem 'webrick', '~> 1.8'               # dev server backend for rackup
end

# Only bin/slo-report (the weekly SLO report) uses this gem, never the function.
# SAM's Ruby build skips the development and test groups, so it stays out of the
# Lambda bundle (ci.yml checks that).
group :development do
  # Held at 1.149.x: later releases need aws-sdk-core >= 3.258, and raising that
  # would change a gem the Lambda function ships. Relax with `bundle update` when
  # aws-sdk-core is updated on purpose.
  gem 'aws-sdk-cloudwatch', '~> 1.164.0', require: false
end

# gem "rails"

gem "openapi_first", "~> 4.5", group: :test

gem "pact", "~> 2.1", group: :test

gem "opentelemetry-exporter-otlp", "~> 0.37.1"
gem "opentelemetry-propagator-xray", "~> 0.27.0"
gem "opentelemetry-sdk", "~> 1.13"
