# frozen_string_literal: true

require "json"
require "set"
require_relative "line_ranges"

module Minitest
  module Crystalball
    # The test map: for each test file, the project files it executed, the
    # templates it rendered, the translation keys and tables it used, the files
    # it read, the directories it listed, the data files it loaded (with the
    # line that loaded each) and the marks it carries; plus the files executed
    # during boot and the data files loaded then.
    class Map
      KINDS = %w[files templates keys tables reads marks globs loads].freeze
      VERSION = 1

      attr_reader :tests, :boot_files, :boot_lines, :metadata

      # Joins the records-*.jsonl and boot-*.json files a recording wrote.
      def self.merge(dir, metadata = {})
        tests = Hash.new { |h, k| h[k] = KINDS.to_h { |kind| [kind, Set.new] }.merge("count" => 0, "lines" => {}) }
        cost = Hash.new(0)
        Dir[File.join(dir, "records-*.jsonl")].sort.each do |file|
          File.foreach(file) do |line|
            next if line.strip.empty?

            row = JSON.parse(line)
            entry = tests[row.fetch("test_file")]
            entry["count"] += 1
            KINDS.each { |kind| entry[kind].merge(row.fetch(kind, [])) }
            row.fetch("lines", {}).each do |file, ranges|
              (entry["lines"][file] ||= Set.new).merge(LineRanges.decode(ranges))
            end
            row.fetch("cost_us", {}).each { |name, us| cost[name] += us }
          end
        end

        boot_files = Set.new
        boot_lines = Hash.new { |h, k| h[k] = Set.new }
        boot_data_loads = Hash.new { |h, k| h[k] = Set.new }
        load_lines = Hash.new { |h, k| h[k] = Set.new }
        statuses = Set.new
        Dir[File.join(dir, "boot-*.json")].each do |f|
          data = JSON.parse(File.read(f))
          boot_files.merge(data.fetch("boot_files", []))
          data.fetch("boot_lines", {}).each { |path, numbers| boot_lines[path].merge(numbers) }
          data.fetch("data_loads", {}).each { |path, sites| boot_data_loads[path].merge(sites) }
          data.fetch("load_lines", {}).each { |path, numbers| load_lines[path].merge(numbers) }
          statuses << data["data_loads_status"] if data.key?("data_loads_status")
        end
        # One process that could not see every load makes the whole map's
        # data loads incomplete.
        status = statuses.find { |s| s != "recorded" } || statuses.first
        metadata = metadata.merge("data_loads" => status) if status

        new(
          tests: tests.transform_values do |e|
            e.to_h do |k, v|
              if k == "lines" then [k, v.transform_values { |set| LineRanges.encode(set) }]
              else [k, v.is_a?(Set) ? v.to_a.sort : v]
              end
            end
          end,
          boot_files: boot_files.to_a.sort,
          boot_lines: boot_lines.transform_values { |set| set.to_a.sort },
          boot_data_loads: boot_data_loads.transform_values { |set| set.to_a.sort },
          load_lines: load_lines.transform_values { |set| set.to_a.sort },
          metadata: cost.empty? ? metadata : metadata.merge("recording_cost_seconds" => recording_cost(cost))
        )
      end

      # Seconds spent inside the recorder, summed over every test of every
      # process (so over the workers, not wall time), per strategy and in all.
      def self.recording_cost(cost_us)
        seconds = cost_us.sort.to_h { |name, us| [name, (us / 1_000_000.0).round(1)] }
        seconds.merge("total" => (cost_us.values.sum / 1_000_000.0).round(1))
      end

      def self.load(path)
        data = JSON.parse(File.read(path))
        unless data["version"] == VERSION
          raise ArgumentError, "map version #{data['version'].inspect}, expected #{VERSION}"
        end

        new(tests: data.fetch("tests"), boot_files: data.fetch("boot_files", []),
            boot_lines: data.fetch("boot_lines", {}), boot_data_loads: data.fetch("boot_data_loads", {}),
            load_lines: data.fetch("load_lines", {}), metadata: data.fetch("metadata", {}))
      end

      attr_reader :boot_data_loads, :load_lines

      def initialize(tests:, boot_files: [], boot_lines: {}, boot_data_loads: {}, load_lines: {}, metadata: {})
        @tests = tests
        @boot_files = Set.new(boot_files)
        @boot_lines = boot_lines.transform_values { |numbers| Set.new(numbers) }
        @boot_data_loads = boot_data_loads.transform_values { |sites| Set.new(sites) }
        @load_lines = load_lines.transform_values { |numbers| Set.new(numbers) }
        @metadata = metadata
        @index = nil
      end

      def dump(path)
        File.write(path, JSON.pretty_generate(to_h))
      end

      def to_h
        { "version" => VERSION, "metadata" => metadata, "boot_files" => boot_files.to_a.sort,
          "boot_lines" => boot_lines.transform_values { |set| set.to_a.sort },
          "boot_data_loads" => boot_data_loads.transform_values { |set| set.to_a.sort },
          "load_lines" => load_lines.transform_values { |set| set.to_a.sort }, "tests" => tests }
      end

      # Test files whose recorded `kind` contains `value`.
      def tests_with(kind, value)
        index.fetch(kind).fetch(value) { Set.new }
      end

      # Any recorded dependency (files, templates, reads) equal to `path`.
      def tests_touching(path)
        %w[files templates reads].reduce(Set.new) { |acc, kind| acc | tests_with(kind, path) }
      end

      # Adds `files` to every test that touched `target`. For dependencies a
      # subprocess loads (an import closure computed outside Ruby): a change to
      # one of them then selects exactly the tests that ran the Ruby side.
      def attach!(target, files)
        tests.each_value do |entry|
          next unless %w[files templates reads].any? { |kind| entry.fetch(kind, []).include?(target) }

          entry["files"] = (entry.fetch("files", []) | files).sort
        end
        @index = nil
        self
      end

      # Whether the map holds per-line data for `path` in any test.
      def lines?(path)
        @lines_index ||= tests.each_with_object(Set.new) { |(_, e), set| set.merge(e.fetch("lines", {}).keys) }
        @lines_index.include?(path)
      end

      # Tests that touched `path` and ran a line inside any of `ranges`.
      def tests_running(path, ranges)
        tests_touching(path).select do |test|
          text = tests.dig(test, "lines", path)
          text && ranges.any? { |range| LineRanges.intersect?(text, range) }
        end.to_set
      end

      # Test files that listed a directory `path` falls in (a recorded glob
      # pattern matches it): a file added there later is one they pick up.
      def tests_listing(path)
        index.fetch("globs").each_with_object(Set.new) do |(pattern, tests), acc|
          acc.merge(tests) if File.fnmatch?(pattern, path, File::FNM_PATHNAME | File::FNM_EXTGLOB)
        end
      end

      # The lines that loaded data file `path`: inside tests ("sites") and
      # while booting or loading the test files ("boot"), each "file:line".
      def data_loads(path)
        @data_loads_index ||= index.fetch("loads").each_with_object(Hash.new { |h, k| h[k] = Set.new }) do |(value, _), acc|
          file, site = value.split("\t", 2)
          acc[file] << site if site
        end
        { "sites" => @data_loads_index.fetch(path, Set.new).to_a.sort,
          "boot" => boot_data_loads.fetch(path, Set.new).to_a.sort }
      end

      def known_path?(path)
        boot_files.include?(path) || !tests_touching(path).empty?
      end

      private

      def index
        @index ||= KINDS.to_h do |kind|
          by_value = Hash.new { |h, k| h[k] = Set.new }
          tests.each { |test_file, entry| entry.fetch(kind, []).each { |value| by_value[value] << test_file } }
          [kind, by_value]
        end
      end
    end
  end
end
