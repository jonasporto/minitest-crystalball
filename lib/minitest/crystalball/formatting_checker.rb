# frozen_string_literal: true

module Minitest
  module Crystalball
    # True when a Ruby or ERB change only touched whitespace or comment lines,
    # which cannot change a test's result. (The idea comes from Crystalball's
    # FormattingChecker.)
    module FormattingChecker
      EXTENSIONS = %w[.rb .erb .rake].freeze

      def self.applicable?(path)
        EXTENSIONS.include?(File.extname(path))
      end

      def self.pure_formatting?(path, before, after)
        return false unless applicable?(path) && before && after

        significant(before) == significant(after)
      end

      def self.significant(source)
        source.lines.filter_map do |line|
          stripped = line.gsub(/\s+/, "")
          next if stripped.empty? || stripped.start_with?("#") || stripped.start_with?("<%#")

          stripped
        end
      end
    end
  end
end
