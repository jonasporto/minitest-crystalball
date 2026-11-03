# frozen_string_literal: true

module Minitest
  module Crystalball
    module Strategies
      # Files the test opened for reading inside the project (YAML, JSON,
      # Markdown, configuration read at runtime). The same signal Stripe's
      # selective test execution records at the syscall level, taken here at the
      # Ruby level. Files opened outside a test (during boot) are not recorded;
      # the boot snapshot covers those.
      class FileReads
        # Opened with read access: "r", "rb", "r+" or flags without WRONLY.
        def self.read_mode?(mode)
          case mode
          when nil then true
          when Integer then (mode & File::WRONLY).zero?
          else mode.to_s.empty? || mode.to_s.start_with?("r")
          end
        end

        module ReadHook
          %i[read binread readlines foreach].each do |method|
            define_method(method) do |path, *args, **kwargs, &block|
              Minitest::Crystalball::Strategies::FileReads.note(path)
              super(path, *args, **kwargs, &block)
            end
          end
        end

        module OpenHook
          def open(path, mode = nil, *args, **kwargs, &block)
            Minitest::Crystalball::Strategies::FileReads.note(path) if FileReads.read_mode?(mode || kwargs[:mode])
            mode.nil? ? super(path, *args, **kwargs, &block) : super(path, mode, *args, **kwargs, &block)
          end
        end

        def self.note(path)
          recorder = Minitest::Crystalball.recorder
          return unless recorder&.recording_test?
          return unless path.is_a?(String) || path.is_a?(Pathname)

          recorder.add(:reads, recorder.paths.relative(path.to_s))
        rescue StandardError
          nil
        end

        def initialize(recorder)
          @recorder = recorder
        end

        def install!
          require "pathname"
          return if File.singleton_class.ancestors.include?(ReadHook)

          File.singleton_class.prepend(ReadHook)
          File.singleton_class.prepend(OpenHook)
          IO.singleton_class.prepend(ReadHook)
        end

        def before(_record); end

        def after(_record); end
      end
    end
  end
end
