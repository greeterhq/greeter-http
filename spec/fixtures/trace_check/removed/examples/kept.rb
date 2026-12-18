# frozen_string_literal: true

# Tag list read as text by spec/trace_check_spec.rb. Never run.
RSpec.describe 'trace check fixture: removed requirements' do
  it 'covers the kept requirement', requirement: 'kept-requirement', scenario: 'kept-scenario' do
    expect(true).to be(true)
  end
end
