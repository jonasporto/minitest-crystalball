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

  # Not on RubyGems yet (the owner's call); this host makes an accidental
  # `gem push` fail.
  spec.metadata["allowed_push_host"] = "https://publishing-not-decided.invalid"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir["lib/**/*.rb", "exe/*", "README.md", "LICENSE", "CHANGELOG.md", "docs/**/*.md"]
  spec.bindir = "exe"
  spec.executables = ["minitest-crystalball"]
  spec.require_paths = ["lib"]

  spec.add_dependency "minitest", ">= 5.16"
end
