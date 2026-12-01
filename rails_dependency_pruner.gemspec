# frozen_string_literal: true

require_relative "lib/rails_dependency_pruner/version"

Gem::Specification.new do |spec|
  spec.name = "rails_dependency_pruner"
  spec.version = RailsDependencyPruner::VERSION
  spec.authors = ["Marian"]
  spec.email = []

  spec.summary = "Static Rails constant dependency analysis and guard shim generation"
  spec.description = "Builds a Rails constant dependency tree, scans app usage, and writes experimental guard shims for unused Rails constants."
  spec.homepage = "https://github.com/marianposaceanu/rails_dependency_pruner"
  spec.license = "MIT"
  spec.required_ruby_version = [">= 4.0", "< 5.0"]

  spec.metadata["source_code_uri"] = spec.homepage

  spec.files = Dir.chdir(__dir__) do
    Dir["README.md", "LICENSE.txt", "Rakefile", "Gemfile", "config/**/*.yml", "docs/**/*.md", "gemfiles/*.gemfile", "lib/**/*.rb", "exe/*", "test/**/*.rb"]
  end
  spec.bindir = "exe"
  spec.executables = ["rails-dependency-pruner"]
  spec.require_paths = ["lib"]

  spec.add_development_dependency "bootsnap", "~> 1.26"
  spec.add_development_dependency "sqlite3", "~> 2.0"

  spec.add_dependency "prism", "~> 1.0"
  spec.add_dependency "rails", ">= 8.0", "< 9.0"
end
