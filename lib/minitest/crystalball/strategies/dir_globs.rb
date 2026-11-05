# frozen_string_literal: true

module Minitest
  module Crystalball
    module Strategies
      # The directory listings a test made inside the project, as glob patterns
      # relative to the root: Dir.glob and Dir[] record their pattern, and
      # Dir.children, each_child, entries and foreach record "<dir>/*". A file
      # added after the recording is in no test's files or reads, but a test
      # that lists its directory still picks it up (every stylesheet, every
      # rules file, every tool), so the predictor matches new paths against
      # these. Listings made outside a test (during boot, or while a test file
      # loads) are not recorded.
      class DirGlobs
        module GlobHook
          def glob(pattern, *args, **kwargs, &block)
            Minitest::Crystalball::Strategies::DirGlobs.note(pattern, kwargs[:base])
            super
          end

          def [](*patterns, **kwargs)
            Minitest::Crystalball::Strategies::DirGlobs.note(patterns, kwargs[:base])
            super
          end

          %i[children each_child entries foreach].each do |method|
            define_method(method) do |dir, *args, **kwargs, &block|
              Minitest::Crystalball::Strategies::DirGlobs.note(File.join(dir.to_s, "*"), nil)
              super(dir, *args, **kwargs, &block)
            end
          end
        end

        def self.note(patterns, base)
          recorder = Minitest::Crystalball.recorder
          return unless recorder&.recording_test?

          Array(patterns).each do |pattern|
            next unless pattern.is_a?(String) || pattern.is_a?(Pathname)

            absolute = File.expand_path(pattern.to_s, base ? File.expand_path(base.to_s) : Dir.pwd)
            recorder.add(:globs, recorder.paths.relative(absolute))
          end
        rescue StandardError
          nil
        end

        def initialize(recorder)
          @recorder = recorder
        end

        def install!
          require "pathname"
          return if Dir.singleton_class.ancestors.include?(GlobHook)

          Dir.singleton_class.prepend(GlobHook)
        end

        def before(_record); end

        def after(_record); end
      end
    end
  end
end
