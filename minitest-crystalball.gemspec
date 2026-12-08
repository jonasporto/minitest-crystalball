# frozen_string_literal: true

require_relative "lib/minitest/crystalball/version"

Gem::Specification.new do |spec|
  spec.name = "minitest-crystalball"
  spec.version = Minitest::Crystalball::VERSION
  spec.authors = ["Jonas Porto"]
  spec.license = "MIT"
  spec.summary = "Regression test selection for Minitest: run only the tests a change can affect."
  spec.description = <<~TEXT
    Records what each test executes, renders, looks up and reads during a full run,
    then selects the test files a git diff can affect. Whatever the map cannot
    explain selects more tests, never fewer. Inspired by Crystalball (RSpec).
  TEXT
  # 3.3: Prism, which method-level selection and the load-time rule need, is in
  # the standard library from there on.
  spec.required_ruby_version = ">= 3.3"

  spec.homepage = "https://github.com/jonasporto/minitest-crystalball"
  spec.metadata["allowed_push_host"] = "https://rubygems.org"
  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["bug_tracker_uri"] = "#{spec.homepage}/issues"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir["lib/**/*.rb", "exe/*", "README.md", "LICENSE", "CHANGELOG.md"]
  spec.bindir = "exe"
  spec.executables = ["minitest-crystalball"]
  spec.require_paths = ["lib"]

  spec.add_dependency "minitest", ">= 5.16"
end
