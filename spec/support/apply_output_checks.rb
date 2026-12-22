# frozen_string_literal: true

# Reads what a failed apply step printed (apply-on-merge, design.md D5, D7, S5).
# The log of a failed step holds only its `Error:` lines, between a
# ::stop-commands::<token> line and the ::<token>:: line that ends it, with
# the token made at run time, and a fixed ::error:: line after them.
module ApplyOutputChecks
  PLAN_MARKER = 'PLAN-VALUE-MARKER-5K2'
  GH_MARKER = 'GH-STDERR-MARKER-8M4'
  ACCOUNT = '123456789012'

  def plan_marker = PLAN_MARKER

  def gh_marker = GH_MARKER

  def account = ACCOUNT

  # { token:, between:, after: } of the output, or a failed expectation.
  def stop_block(output)
    lines = output.lines.map(&:chomp)
    start = lines.index { |line| line.match?(/\A::stop-commands::[0-9a-f]{16,}\z/) }
    expect(start).not_to be_nil, "no ::stop-commands::<token> line in the output:\n#{output}"
    token = lines[start].split('::').last
    finish = lines.index("::#{token}::")
    expect(finish).not_to be_nil, "no ::#{token}:: line after the ::stop-commands:: line"
    { token: token, between: lines[(start + 1)...finish], after: lines[(finish + 1)..] }
  end

  def error_line?(output) = output.lines.any? { |line| line.start_with?('::error::') }

  # The needles of a list that the output holds.
  def leaked(output, *needles) = needles.flatten.select { |needle| output.include?(needle) }

  # The checks every failed step shares: the Error: lines between the markers,
  # cut to 300 characters, masked, a fixed ::error:: line after them, and no
  # marker value anywhere. Returns the token.
  def expect_only_masked_error_lines(result, step)
    output = step_result(result, step)[:output]
    block = stop_block(output)
    expect_error_lines(block[:between])
    expect(block[:after].grep(/\A::error::/)).not_to be_empty, "no ::error:: line after the block:\n#{output}"
    expect(leaked(output, PLAN_MARKER, GH_MARKER, ACCOUNT, 'arn:aws')).to eq([])
    expect(result[:summary]).not_to include(PLAN_MARKER)
    block[:token]
  end

  def expect_error_lines(lines)
    expect(lines).not_to be_empty
    expect(lines).to all(match(/\A(│ )?Error:/))
    expect(lines.map(&:length).max).to be <= 300
    expect(lines.join("\n")).to include('REDACTED')
  end
end
