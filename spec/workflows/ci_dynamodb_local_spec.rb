# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for the ci-and-local-tooling change (capability: dependency-scanning,
# requirement "CI starts DynamoDB Local from a pinned image on the public ECR
# registry"; design.md D1 and security review S1). Structural reads of
# .github/workflows/ci.yml, the other workflow files and README.md. Nothing here
# touches the network or Docker. CI_WORKFLOW points the spec at another file in
# place of ci.yml, as in ci_functional_job_spec.rb.
RSpec.describe 'CI DynamoDB Local image' do
  let(:image) do
    'public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:3.3.2@' \
      'sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86'
  end
  let(:command) do
    "docker run --rm -d --name ddb-local -p 8000:8000 #{image} -jar DynamoDBLocal.jar -inMemory -sharedDb"
  end
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:default_workflow) { File.join(repo_root, '.github', 'workflows', 'ci.yml') }
  let(:workflow_path) { ENV.fetch('CI_WORKFLOW', default_workflow) }
  let(:jobs) { YAML.safe_load_file(workflow_path, aliases: false).fetch('jobs') }

  # The job named "Functional Test". Raises when it is missing, so the examples
  # cannot pass by checking nothing.
  def functional_job
    job = jobs.values.find { |candidate| candidate['name'] == 'Functional Test' }
    raise 'ci.yml has no job named "Functional Test"' if job.nil?

    job
  end

  # Line continuations joined, so a command is one line.
  def joined(text) = text.gsub(/\s*\\\n\s*/, ' ')

  def docker_runs(text) = joined(text).scan(/docker run [^\n]*/).map(&:strip)

  # Every occurrence of `dynamodb-local` left in the text once each use of the
  # pinned image is taken out. Case does not matter.
  def stray_references(text)
    text.gsub(image, '').lines.each_with_index.filter_map do |line, index|
      "line #{index + 1}: #{line.strip}" if line.match?(/dynamodb-local/i)
    end
  end

  # ci.yml (or CI_WORKFLOW in its place), the other workflows and the README.
  def checked_files
    workflows = Dir[File.join(repo_root, '.github', 'workflows', '*.{yml,yaml}')] - [default_workflow]
    (workflows + [workflow_path, File.join(repo_root, 'README.md')]).uniq
  end

  it 'starts DynamoDB Local in the Functional Test job from the pinned image',
     requirement: 'ci-starts-dynamodb-local-from-a-pinned-image-on-the-public-ecr-registry',
     scenario: 'the-ci-job-uses-the-pinned-image' do
    commands = functional_job.fetch('steps', []).filter_map { |step| step['run'] }
    runs = commands.select { |run| run.include?('docker run') }

    expect(runs.size).to eq(1), "the Functional Test job has #{runs.size} docker run steps, not 1"
    expect(docker_runs(runs.first)).to eq([command])
  end

  it 'uses that image in both README commands, and no file names another DynamoDB Local image',
     :aggregate_failures,
     requirement: 'ci-starts-dynamodb-local-from-a-pinned-image-on-the-public-ecr-registry',
     scenario: 'the-readme-uses-the-ci-image-and-nothing-names-amazon-dynamodb-local' do
    # The rule finds each way of naming another image, and accepts the pinned one.
    ['amazon/dynamodb-local', 'docker run amazon/dynamodb-local:latest',
     'public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:latest'].each do |sample|
      expect(stray_references(sample)).not_to be_empty, "the rule accepts #{sample}"
    end
    expect(stray_references(command)).to be_empty

    readme = File.read(File.join(repo_root, 'README.md'))
    expect(docker_runs(readme)).to eq([command, command])
    checked_files.each do |path|
      expect(stray_references(File.read(path))).to eq([]), "#{path.delete_prefix("#{repo_root}/")} names another image"
    end
  end
end
