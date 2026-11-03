# frozen_string_literal: true

require "coverage"

module Minitest
  module Crystalball
    module Strategies
      # Files whose line counters moved while the test ran. Uses
      # Coverage.peek_result, which does not reset the counters, so it works
      # beside SimpleCov. Coverage must start before the code under test is
      # loaded (Minitest::Crystalball.start_coverage!).
      #
      # Known blind spot: a class body (associations, validations, constants)
      # runs once, when the class is first loaded, so only the test that loaded
      # it sees those lines.
      class Coverage
        def self.lines_of(value)
          value.is_a?(Hash) ? value[:lines] : value
        end

        # Files with at least one executed line so far.
        def self.executed_files(paths)
          executed_lines(paths).keys
        end

        # { relative path => [1-based numbers of the lines executed so far] }
        def self.executed_lines(paths)
          return {} unless ::Coverage.running?

          ::Coverage.peek_result.each_with_object({}) do |(path, value), out|
            rel = paths.relative(path)
            next unless rel

            numbers = (lines_of(value) || []).each_with_index.filter_map { |count, i| i + 1 if count.to_i.positive? }
            out[rel] = numbers if numbers.any?
          end
        end

        def initialize(recorder)
          @recorder = recorder
          @before = nil
        end

        def install!
          return if ::Coverage.running?

          warn "minitest-crystalball: coverage is not running; call Minitest::Crystalball.start_coverage! " \
               "before loading the code under test. Ruby files will be missing from the map."
        end

        def before(_record)
          @before = ::Coverage.running? ? ::Coverage.peek_result : nil
        end

        def after(record)
          return unless @before

          ::Coverage.peek_result.each do |path, value|
            before = self.class.lines_of(@before[path])
            after = self.class.lines_of(value)
            next if before == after

            rel = @recorder.paths.relative(path)
            next unless rel

            record.add(:files, rel)
            ran = (after || []).each_index.select { |i| after[i].to_i > (before ? before[i].to_i : 0) }
            record.add_lines(rel, ran.map { |i| i + 1 })
          end
        ensure
          @before = nil
        end
      end
    end
  end
end
