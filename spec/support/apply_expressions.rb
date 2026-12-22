# frozen_string_literal: true

# Resolves the `${{ }}` expressions of a step's env and evaluates a step's
# `if:` for spec/support/apply_step_runner.rb. The context is
# { values:, outputs: { step id => { name => value } }, env: }.
#
# An output of a step that ran in the same sequence has its real value. An
# output of a step that did not run gets a default chosen by the output's name
# (design.md names none), so a step runs alone: a name with "merged" is the
# pull request's merged_at, "head" or "pr_sha" its head SHA, "number" or "pull"
# its number, "tag" the release tag, "digest" the plan digest, "approved"
# false, and "root_ref" the root ref. Any other expression is "placeholder".
module ApplyExpressions
  EXPRESSION = /\$\{\{\s*(.*?)\s*\}\}/
  OUTPUT_NAMES = [[/merged/, :merged_at], [/head|pr_?sha/, :head_sha], [/number|\Apr\z|pull/, :number],
                  [/tag/, :tag], [/digest/, :digest], [/approved/, :approved],
                  [/root_ref|\Aref\z/, :root_ref]].freeze
  CONTEXT_VALUES = { 'github.sha' => :merge_sha, 'github.event.before' => :before,
                     'github.run_attempt' => :attempt, 'github.repository' => :repo,
                     'vars.AWS_DEPLOY_ROLE_ARN' => :role_arn }.freeze

  def resolve_expression(text, ctx)
    text.to_s.gsub(EXPRESSION) { expression_value(Regexp.last_match(1), ctx).to_s }
  end

  def expression_value(expr, ctx)
    key = CONTEXT_VALUES[expr]
    return ctx[:values].fetch(key) if key

    case expr
    when 'github.token', 'secrets.GITHUB_TOKEN' then 'fake-token'
    when 'vars.AWS_REGION' then 'eu-west-2'
    when /\Aenv\.(\w+)\z/ then ctx[:env][Regexp.last_match(1)].to_s
    when /\A(?:steps|needs)\.([\w-]+)\.outputs\.([\w-]+)\z/
      output_value(ctx, Regexp.last_match(1), Regexp.last_match(2))
    else 'placeholder'
    end
  end

  def output_value(ctx, step_id, name)
    ran = ctx[:outputs].dig(step_id, name)
    return ran if ran

    key = OUTPUT_NAMES.find { |pattern, _key| name.match?(pattern) }&.last
    key ? ctx[:values].fetch(key).to_s : 'placeholder'
  end

  # GitHub's rule: a condition with no status function means success() &&
  # (condition). Supports ==, !=, a bare steps/env value, !, && and ||, and
  # fails the example for anything else, so the runner never guesses.
  def condition_holds?(raw, ctx, passing)
    return passing if raw.nil?

    expr = raw.to_s.gsub(/\$\{\{|\}\}/, '').strip
    result = expr.split('||').any? { |term| term.split('&&').all? { |atom| atom_holds?(atom.strip, ctx, passing) } }
    expr.match?(/\b(?:always|failure|cancelled)\(\)/) ? result : passing && result
  end

  def atom_holds?(atom, ctx, passing)
    case atom
    when 'success()' then passing
    when 'always()', '!cancelled()' then true
    when 'failure()' then !passing
    when 'cancelled()' then false
    when /\A(\S+)\s*(==|!=)\s*'([^']*)'\z/
      same = expression_value(Regexp.last_match(1), ctx).to_s == Regexp.last_match(3)
      Regexp.last_match(2) == '==' ? same : !same
    when /\A(!?)((?:steps|env)\.\S+)\z/
      set = !['', 'false'].include?(expression_value(Regexp.last_match(2), ctx).to_s)
      Regexp.last_match(1) == '!' ? !set : set
    else raise "the spec runner cannot evaluate the if: condition #{atom.inspect}"
    end
  end
end
