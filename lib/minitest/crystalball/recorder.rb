# frozen_string_literal: true

require "json"
require "fileutils"
require "set"
require_relative "paths"
require_relative "line_ranges"
require_relative "strategies/coverage"
require_relative "strategies/notifications"
require_relative "strategies/i18n_keys"
require_relative "strategies/file_reads"
require_relative "strategies/dir_globs"
require_relative "strategies/data_loads"

module Minitest
  module Crystalball
    # Records, for each test, the dependencies the strategies observe, and
    # appends one JSON line per test to a file per process. Parallel workers
    # forked after the recorder started write their own files; `merge` joins
    # them. One test runs at a time per process, so the current record is
    # process-wide: work a test triggers in another thread of the same process
    # (an embedded server) is attributed to it too.
    class Recorder
      KINDS = %i[files templates keys tables reads marks globs loads].freeze

      STRATEGIES = {
        "coverage" => Strategies::Coverage,
        "notifications" => Strategies::Notifications,
        "i18n" => Strategies::I18nKeys,
        "file_reads" => Strategies::FileReads,
        "dir_globs" => Strategies::DirGlobs
      }.freeze

      Record = Struct.new(:test_file, :test, :data, :lines, :cost) do
        def add(kind, value)
          data[kind] << value if value
        end

        def add_lines(file, numbers)
          (lines[file] ||= Set.new).merge(numbers)
        end

        def to_h
          { "test_file" => test_file, "test" => test }
            .merge(data.to_h { |kind, values| [kind.to_s, values.to_a.sort] })
            .merge("lines" => lines.to_h { |file, numbers| [file, LineRanges.encode(numbers)] })
            .merge(cost && !cost.empty? ? { "cost_us" => cost.transform_values(&:round) } : {})
        end
      end

      attr_reader :paths, :output_dir

      def initialize(output_dir:, root: Dir.pwd, strategies: nil)
        @output_dir = File.expand_path(output_dir)
        @paths = Paths.new(root)
        names = strategies || ENV.fetch("CRYSTALBALL_STRATEGIES", STRATEGIES.keys.join(",")).split(",")
        @strategies = names.map(&:strip).reject(&:empty?).map do |name|
          STRATEGIES.fetch(name) { raise ArgumentError, "unknown strategy #{name.inspect}" }.new(self)
        end
        @current = nil
        @io = nil
        @io_pid = nil
      end

      def start!
        FileUtils.mkdir_p(output_dir)
        @strategies.each(&:install!)
        boot = Crystalball.boot_lines || Strategies::Coverage.executed_lines(paths)
        write_boot(boot, Crystalball.boot_lines ? lines_since(boot) : {})
        self
      end

      def record(klass, name)
        record = Record.new(test_file_for(klass, name), "#{klass.name}##{name}", KINDS.to_h { |k| [k, Set.new] }, {},
                            Hash.new(0))
        @strategies.each { |s| timed(record, s) { s.before(record) } }
        @current = record
        yield
      ensure
        @current = nil
        if record
          @strategies.reverse_each { |s| timed(record, s) { s.after(record) } }
          # A line cannot carry the time spent writing it: the next test of
          # this process carries it instead.
          record.cost["write"] += @write_us if @write_us&.positive?
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond)
          write(record)
          @write_us = Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond) - started
        end
      end

      def add(kind, value)
        @current&.add(kind, value)
      end

      def mark(name)
        add(:marks, name)
      end

      def recording_test?
        !@current.nil?
      end

      private

      # What recording costs, per strategy and per test, in microseconds of
      # wall time inside the recorder: `merge` adds it up, so a suite that
      # grows shows where the recording time goes before it hurts.
      def timed(record, strategy)
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond)
        yield
      ensure
        name = STRATEGIES.key(strategy.class) || strategy.class.name
        record.cost[name] += Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond) - started
      end

      def test_file_for(klass, name)
        path = default_test_file(klass, name)
        resolver = Crystalball.test_file_resolver
        resolver ? resolver.call(klass, name, path).to_s : path
      end

      def default_test_file(klass, name)
        location = klass.instance_method(name).source_location&.first
        paths.relative(location) || paths.relative(const_location(klass)) || location.to_s
      rescue NameError
        paths.relative(const_location(klass)).to_s
      end

      def const_location(klass)
        klass.name && Object.const_source_location(klass.name)&.first
      rescue NameError
        nil
      end

      def write(record)
        stream.puts(JSON.generate(record.to_h))
        stream.flush
      end

      def stream
        return @io if @io && @io_pid == Process.pid

        @io_pid = Process.pid
        @io = File.open(File.join(output_dir, "records-#{Process.pid}.jsonl"), "a")
      end

      # The files executed during boot, with the lines that ran: a later change
      # to one of those lines (a class body, a method definition) can affect
      # every test; a change to other lines (a method body) cannot.
      def write_boot(lines, load_lines)
        File.write(File.join(output_dir, "boot-#{Process.pid}.json"),
                   JSON.generate({ "boot_files" => lines.keys.sort, "boot_lines" => lines.sort.to_h,
                                   "load_lines" => load_lines.sort.to_h }.merge(data_loads)))
      end

      # The lines that ran after the boot snapshot and before the first test:
      # while the test files and what they require loaded (a helper's module
      # body, a constant, a `setup do` registered at include time). No test
      # carries them, so the predictor runs everything when one changes.
      def lines_since(boot)
        Strategies::Coverage.executed_lines(paths).each_with_object({}) do |(file, numbers), out|
          extra = numbers - boot.fetch(file, [])
          out[file] = extra.sort if extra.any?
        end
      end

      # The data files loaded while booting, and whether every load could be
      # seen; nothing when nobody asked to watch them.
      def data_loads
        return {} unless Strategies::DataLoads.watching?

        why = Strategies::DataLoads.incomplete
        { "data_loads" => Strategies::DataLoads.boot_loads, "data_loads_status" => why ? "incomplete: #{why}" : "recorded" }
      end
    end

    class << self
      attr_accessor :boot_lines
    end
  end
end
