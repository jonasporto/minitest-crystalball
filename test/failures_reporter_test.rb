# frozen_string_literal: true

require_relative "test_helper"
require "minitest/crystalball"

# A run that is stopped (a hung worker, a timeout) never reaches report: what
# failed before that must already be on disk.
class FailuresReporterTest < Minitest::Test
  Result = Struct.new(:klass, :name, :source_location, :failures, keyword_init: true) do
    def passed? = false
    def skipped? = false
  end

  def test_each_failure_is_on_disk_before_the_run_ends
    Dir.mktmpdir do |dir|
      path = File.join(dir, "failures.json")
      reporter = Minitest::Crystalball::FailuresReporter.new(path, root: dir)
      reporter.record(Result.new(klass: "ATest", name: "test_x", source_location: [File.join(dir, "test/a_test.rb"), 3], failures: []))

      assert_equal [["test/a_test.rb", "ATest#test_x"]],
                   JSON.parse(File.read(path)).fetch("failures").map { |f| f.values_at("test_file", "test") }
    end
  end
end
