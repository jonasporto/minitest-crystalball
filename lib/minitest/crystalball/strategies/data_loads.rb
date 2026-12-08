# frozen_string_literal: true

require "set"

module Minitest
  module Crystalball
    module Strategies
      # Which line of the project loaded each data file (YAML through Psych,
      # anything through File.read), during boot as well as inside tests. A
      # file loaded once and kept in memory is read by one test only, so line
      # coverage cannot say who depends on its values; the line that loaded it
      # can: the tests that ran the method holding that line are the ones that
      # reach the values (the predictor's `data_files`).
      #
      # Watching starts with Minitest::Crystalball.watch_data_loads!, before
      # the application boots. Inside a test the load goes into that test's
      # record ("<file>\t<site>"); outside any test (boot, a test file being
      # loaded) it is kept as a boot load, written with the boot snapshot.
      # Ruby files are code, not data: coverage covers them.
      #
      # Bootsnap's YAML compile cache answers Psych.load_file without calling
      # it, so a recording with that cache on sees nothing it serves:
      # `incomplete` says so, and the predictor runs everything for data files.
      class DataLoads
        module PsychHook
          %i[load_file safe_load_file unsafe_load_file].each do |method|
            define_method(method) do |path, *args, **kwargs, &block|
              Minitest::Crystalball::Strategies::DataLoads.note(path)
              super(path, *args, **kwargs, &block)
            end
          end
        end

        module ReadHook
          %i[read binread readlines].each do |method|
            define_method(method) do |path, *args, **kwargs, &block|
              Minitest::Crystalball::Strategies::DataLoads.note(path)
              super(path, *args, **kwargs, &block)
            end
          end
        end

        GEM_DIR = File.expand_path("../..", __dir__)
        # Matched against the path inside the project, never above its root: a
        # project under /tmp (Linux temporary directories) is still recorded.
        SKIP = %r{\A/(?:vendor|node_modules|tmp)/}

        class << self
          attr_reader :root

          def install!(root = Dir.pwd)
            return if @root

            require "yaml"
            @root = File.expand_path(root)
            @boot = Hash.new { |h, k| h[k] = Set.new }
            ::Psych.singleton_class.prepend(PsychHook)
            File.singleton_class.prepend(ReadHook)
          end

          def watching?
            !@root.nil?
          end

          # file => [site, ...] for the loads seen outside any test.
          def boot_loads
            (@boot || {}).sort.to_h { |file, sites| [file, sites.to_a.sort] }
          end

          # nil when every load reached the hook; otherwise why not.
          def incomplete
            ancestors = ::Psych.singleton_class.ancestors
            index = ancestors.index(PsychHook)
            ahead = index && ancestors[0...index].find { |m| m.name.to_s.start_with?("Bootsnap") }
            "#{ahead.name} answered Psych.load_file before the hook" if ahead
          end

          def note(path)
            return unless @root && (path.is_a?(String) || path.is_a?(Pathname))

            absolute = File.expand_path(path.to_s)
            return unless absolute.start_with?("#{@root}/") && !absolute.end_with?(".rb") && !skipped?(absolute)
            return unless (site = site_of(caller_locations(2, 60)))

            file = absolute.delete_prefix("#{@root}/")
            recorder = Minitest::Crystalball.recorder
            if recorder&.recording_test?
              recorder.add(:loads, "#{file}\t#{site}")
            else
              @boot[file] << site
            end
          rescue StandardError
            nil
          end

          private

          def skipped?(absolute)
            SKIP.match?(absolute.delete_prefix(@root))
          end

          # The first frame in the project's own code: past the hooks, the
          # gems (bootsnap, Rails' config_for) and vendored code.
          def site_of(locations)
            location = locations.find do |l|
              p = l.absolute_path
              p&.start_with?("#{@root}/") && !p.start_with?(GEM_DIR) && !skipped?(p)
            end
            location && "#{location.absolute_path.delete_prefix("#{@root}/")}:#{location.lineno}"
          end
        end
      end
    end
  end
end
