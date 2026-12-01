# frozen_string_literal: true

require "action_view"
require "active_support/core_ext/string/inflections"
require "digest"
require "json"
require "pathname"
require "rails"
require "rails/application/configuration"
require "timeout"
require "tmpdir"

abort "Use CRuby 4.x" if RUBY_ENGINE != "ruby" || !RUBY_VERSION.start_with?("4.")
abort "Use Rails 8.1.4.1" if Rails.version != "8.1.4.1"

mode = ARGV.fetch(0)
ActionView.render_tracker = mode == "ruby" ? :ruby : :erb
require "action_view/dependency_tracker"
require "rails/test_unit/runner"

def prism_loaded?
  $LOADED_FEATURES.any? { |path| path.end_with?("/lib/prism.rb") }
end

class FixtureTests
  def self.test(name, &block)
    define_method("test_#{name}", &block)
  end

  def test_method
    :example
  end

  test "block" do
    :example
  end
end

at_boot = prism_loaded?
checks = []
case mode
when "erb", "ruby"
  sources = [
    '<%= render "items/card" %>', '<%= render partial: "items/card", locals: {n: 1} %>',
    '<%= render template: "items/show" %>', '<%= render partial: "items/row", collection: [] %>',
    '<%# Template Dependency: items/footer %>', "plain text"
  ]
  sources.each do |source|
    template = ActionView::Template.new(
      source, "fixture", ActionView::Template.handler_for_extension(:erb),
      locals: [], virtual_path: "items/show", format: :html
    )
    checks << ActionView::DependencyTracker.find_dependencies("items/show", template)
  end
  raise "Missing partial dependency" if checks.first != ["items/card"]
when "lines"
  %i[test_method test_block].each do |method|
    file, first = FixtureTests.instance_method(method).source_location
    path, range = Rails::TestUnit::TestParser.definition_for(FixtureTests.instance_method(method))
    raise "Wrong source range" if path != file || range != (first..first + 2)
    [first.to_s, (first + 1).to_s, "#{first}-#{first + 2}", (first + 3).to_s].each do |line|
      checks << (Rails::TestUnit::Filter.new(FixtureTests, file, line) === method)
    end
  end
when "notes"
  annotations = Rails::Application::Configuration.new(Pathname.pwd).annotations
  annotations.register_tags("REVIEW")
  Dir.mktmpdir do |dir|
    path = File.join(dir, "example.rb")
    File.write(path, "# TODO: first\nvalue = 1 # REVIEW: second\n")
    File.write(File.join(dir, "invalid.rb"), "# TODO: ignore invalid source\nclass\n")
    found = Rails::SourceAnnotationExtractor.new(annotations.tags.join("|")).find([dir])
    notes = found.fetch(path).map(&:to_a)
    raise "Wrong source annotations" unless notes == [[1, "TODO", "first"], [2, "REVIEW", "second"]]
    checks << notes << found.keys.map { |file| File.basename(file) }.sort
  end
when "explicit"
  require "action_view/render_parser"
  require "rails/test_unit/test_parser"
  require "rails/source_annotation_extractor"
  checks << Rails::SourceAnnotationExtractor.name << require("rails/source_annotation_extractor")
  checks << ActionView::RenderParser::Default.name << Rails::TestUnit::TestParser.name
  checks << require("action_view/render_parser") << require("rails/test_unit/test_parser")
when "threads"
  gate = Queue.new
  first_uses = [
    -> { ActionView::RenderParser::Default.new("items/show", 'render(partial: "items/card")').render_calls },
    -> { Rails::TestUnit::TestParser.definition_for(FixtureTests.instance_method(:test_method)).last.size },
    -> { Rails::SourceAnnotationExtractor::Annotation.tags }
  ]
  threads = (first_uses * 4).map do |first_use|
    Thread.new do
      gate.pop
      first_use.call
    end
  end
  threads.size.times { gate << true }
  checks.concat(Timeout.timeout(20) { threads.map(&:value) })
else
  abort "Expected erb, ruby, lines, notes, explicit or threads"
end
puts JSON.generate(
  checks: checks.size,
  digest: Digest::SHA256.hexdigest(JSON.generate(checks)),
  prism_at_boot: at_boot,
  prism_after: prism_loaded?
)
