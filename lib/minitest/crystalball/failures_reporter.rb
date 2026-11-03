# frozen_string_literal: true

require "json"
require_relative "paths"

module Minitest
  module Crystalball
    # Writes the failing tests of a run as JSON, so a full run can be compared
    # with what a prediction selected (shadow mode). Enabled by
    # CRYSTALBALL_FAILURES=<path>.
    class FailuresReporter < Minitest::AbstractReporter
      def initialize(path, root: Dir.pwd)
        super()
        @path = path
        @paths = Paths.new(root)
        @failures = []
      end

      def record(result)
        return if result.passed? || result.skipped?

        file = result.source_location&.first
        @failures << {
          "test_file" => @paths.relative(file) || file.to_s,
          "test" => "#{result.klass}##{result.name}",
          "error" => result.failures.any? { |f| f.is_a?(Minitest::UnexpectedError) }
        }
      end

      def report
        File.write(@path, JSON.pretty_generate("failures" => @failures))
      end
    end
  end
end
