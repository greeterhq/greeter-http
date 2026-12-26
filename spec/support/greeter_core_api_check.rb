# frozen_string_literal: true

# Checks the text of vendor/greeter-core-api.md against the greeter-core version
# that Gemfile.lock resolves and against the installed gem (design.md D1).
# Every method returns problems as messages; none raises.
module GreeterCoreApiCheck
  VERSION_TOKEN = /\d+\.\d+\.\d+/
  NAME_PATTERN = /\AGreeter::Core(::[A-Z][A-Za-z]*)*\z/
  HEADING = /^###[ \t]+`([^`\n]+)`/
  LOCK_LINE = /^ {4}greeter-core \((\d+\.\d+\.\d+)\)$/

  module_function

  # The greeter-core version of the `specs:` section of a Gemfile.lock text.
  def locked_version(lockfile_text) = lockfile_text[LOCK_LINE, 1]

  # The messages for every way the text does not name exactly the locked version.
  def version_problems(text, locked)
    found = text.scan(VERSION_TOKEN).uniq
    return ['the file names no version'] if found.empty?

    problems = (found - [locked]).map do |version|
      "the file names greeter-core #{version}, but Gemfile.lock resolves #{locked}"
    end
    problems + placement_problems(text, locked)
  end

  # The backticked names of the `###` headings that start with Greeter::Core.
  def documented_names(text)
    text.scan(HEADING).flatten.select { |name| name.start_with?('Greeter::Core') }
  end

  # The messages for a heading that is not a valid constant name, and for a
  # documented constant the resolver cannot find. The resolver is called only
  # with a name that matches NAME_PATTERN.
  def constant_problems(text, resolver: ->(name) { Object.const_get(name) })
    documented_names(text).filter_map do |name|
      next "the heading `#{name}` is not a valid Greeter::Core constant name" unless name.match?(NAME_PATTERN)

      defined_problem(name, resolver)
    end
  end

  def placement_problems(text, locked)
    problems = []
    problems << "the title line does not name #{locked}" unless text.lines.first.to_s.include?(locked)
    sentence = /Generated from the installed gem source \(`greeter-core #{Regexp.escape(locked)}`\)/
    problems << "the \"Generated from\" sentence does not name #{locked}" unless text.match?(sentence)
    problems
  end

  def defined_problem(name, resolver)
    resolver.call(name)
    nil
  rescue NameError
    "the documented constant #{name} is not defined in the installed gem"
  end
end
