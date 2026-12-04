# frozen_string_literal: true

require 'open3'
require 'rbconfig'

# Compares perf/k6/slos.json with the output of bin/slo-export --stdout for a
# repository root. Test support for the add-slos change.
module SloExportCheck
  module_function

  # @param root [String] a directory holding bin/slo-export, docs/slos.yaml and
  #   perf/k6/slos.json (the repository, or a temporary copy of its layout)
  # @return [String, nil] a failure message, or nil when the export is current
  def call(root:)
    script = File.join(root, 'bin', 'slo-export')
    committed = File.join(root, 'perf', 'k6', 'slos.json')
    return 'bin/slo-export does not exist yet' unless File.file?(script)
    return 'perf/k6/slos.json does not exist yet; run bin/slo-export' unless File.file?(committed)

    stdout, stderr, status = Open3.capture3(RbConfig.ruby, script, '--stdout')
    return "bin/slo-export --stdout failed: #{stderr}" unless status.success?
    return nil if stdout == File.read(committed)

    'perf/k6/slos.json differs from docs/slos.yaml; run bin/slo-export'
  end
end
