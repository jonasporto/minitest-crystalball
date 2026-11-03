# frozen_string_literal: true

module Minitest
  module Crystalball
    module Strategies
      # Translation keys looked up while the test ran, without the locale
      # ("pages.share.title"). Recorded at key level on purpose: with a few
      # large locale files, file level would link every test to every file.
      # Keys built at runtime ("pages.#{kind}.title") are recorded as resolved.
      class I18nKeys
        module TranslateHook
          def translate(locale, key, options = ::I18n::EMPTY_HASH)
            recorder = Minitest::Crystalball.recorder
            if recorder&.recording_test? && key
              begin
                normalized = ::I18n.normalize_keys(nil, key, options[:scope], options[:separator]).join(".")
                recorder.add(:keys, normalized) unless normalized.empty?
              rescue StandardError
                nil
              end
            end
            super
          end
        end

        def initialize(recorder)
          @recorder = recorder
        end

        def install!
          return unless defined?(::I18n::Backend::Base)
          return if ::I18n::Backend::Base.ancestors.include?(TranslateHook)

          ::I18n::Backend::Base.prepend(TranslateHook)
        end

        def before(_record); end

        def after(_record); end
      end
    end
  end
end
