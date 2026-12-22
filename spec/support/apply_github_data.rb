# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'

# The GitHub answers the apply-on-merge specs give the stub gh, and builders
# for the plan comment of plan.yml (its marker line, the `Planned commit:` line
# and one `### Terraform plan (<env>)` section per environment with the report
# of bin/tf-plan-check in a fence). `dirs` is the hash the runner passes to a
# setup lambda. A gh answer is a file in the stub's directory; with `nth` it
# answers only the nth call of that path.
module ApplyGithubData
  COMMENT_MARKER = 'COMMENT-TEXT-MARKER-3K'
  BOT = 'github-actions[bot]'

  def pull_request(**options)
    merged = options.fetch(:merged, true)
    { 'number' => options.fetch(:number, 42), 'state' => merged ? 'closed' : 'open',
      'merged_at' => merged ? options.fetch(:merged_at, v(:merged_at)) : nil,
      'merge_commit_sha' => options.fetch(:merge_sha, v(:merge_sha)),
      'base' => { 'ref' => options.fetch(:base, 'main') },
      'head' => { 'sha' => options.fetch(:head_sha, v(:head_sha)) } }
  end

  def gh_answer(dirs, path, body, nth: nil)
    file = File.join(dirs[:gh], "#{path}#{".#{nth}" if nth}.json")
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, body.is_a?(String) ? body : JSON.generate(body))
  end

  def gh_failure(dirs, path, nth: nil)
    file = File.join(dirs[:gh], "#{path}#{".#{nth}" if nth}.fail")
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, '')
  end

  # One list of pull requests for every lookup, or one list per lookup.
  def gh_pull_requests(dirs, lists, per_lookup: false)
    path = "commits/#{v(:merge_sha)}/pulls"
    return gh_answer(dirs, path, lists) unless per_lookup

    lists.each_with_index { |list, index| gh_answer(dirs, path, list, nth: index + 1) }
  end

  def gh_trees(dirs, merge_tree:, head_tree:)
    gh_answer(dirs, "git/commits/#{v(:merge_sha)}", { 'sha' => v(:merge_sha), 'tree' => { 'sha' => merge_tree } })
    gh_answer(dirs, "git/commits/#{v(:head_sha)}", { 'sha' => v(:head_sha), 'tree' => { 'sha' => head_tree } })
  end

  def digest_for(environment, tag = 'plan') = Digest::SHA256.hexdigest("#{tag}-#{environment}")

  def plan_report(*digests)
    ['plan-check: import 0, add 0, change 1, destroy 0', "aws_lambda_function.fake: update #{COMMENT_MARKER}",
     *digests.map { |digest| "plan-digest: #{digest}" }, 'policy: pass'].join("\n")
  end

  # `section` is a digest String, an Array of digests, or a text for a section
  # that holds no report.
  def comment_section(environment, section)
    heading = "### Terraform plan (#{environment})\n\n"
    return "#{heading}#{section}\n\n" if section.is_a?(String) && !section.match?(/\A\h{64}\z/)

    "#{heading}```\n#{plan_report(*section)}\n```\n\n"
  end

  def plan_comment_text(stage:, prod:, head_sha: v(:head_sha))
    "#{ApplyWorkflowReader::MARKER}\nPlanned commit: #{head_sha}\n\n" \
      "#{comment_section('stage', stage)}#{comment_section('prod', prod)}"
  end

  def bot_comment(text, login: BOT, comment_id: 1001)
    { 'id' => comment_id, 'user' => { 'login' => login }, 'body' => text }
  end

  # The comment as plan.yml writes it, with `digests` for the environment
  # under test and the other environment's own digest in the other section.
  def good_comment(environment, digests: nil, head_sha: v(:head_sha))
    mine = digests || digest_for(environment)
    other = environment == 'stage' ? 'prod' : 'stage'
    sections = { environment => mine, other => digest_for(other) }
    plan_comment_text(stage: sections['stage'], prod: sections['prod'], head_sha: head_sha)
  end
end
