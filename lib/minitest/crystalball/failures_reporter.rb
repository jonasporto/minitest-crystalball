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
          "test_file" => test_file_for(result, @paths.relative(file) || file.to_s),
          "test" => "#{result.klass}##{result.name}",
          "error" => result.failures.any? { |f| f.is_a?(Minitest::UnexpectedError) }
        }
        write
      end

      def report
        write
      end

      private

      # After every failure, so a run that is stopped before it reports
      # (a hung worker, a timeout) still leaves what failed; written whole and
      # renamed, so a stop mid-write never leaves half a file.
      def write
        tmp = "#{@path}.tmp"
        File.write(tmp, JSON.pretty_generate("failures" => @failures))
        File.rename(tmp, @path)
      end

      # The name the recorder gives the same test (Crystalball.test_file_resolver),
      # so a failure and the map's unit can be compared.
      def test_file_for(result, path)
        resolver = Crystalball.test_file_resolver
        klass = Object.const_get(result.klass) if resolver
        klass ? resolver.call(klass, result.name, path).to_s : path
      rescue NameError
        path
      end
    end
  end
end
