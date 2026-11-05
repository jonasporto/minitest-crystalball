# frozen_string_literal: true

require "prism"

module Minitest
  module Crystalball
    # True when a Ruby or ERB change only touched layout or comments, which
    # cannot change a test's result. (The idea comes from Crystalball's
    # FormattingChecker.)
    #
    # Ruby is compared as Prism's tokens without its comments, so a space
    # inside a string or a heredoc, or a line that starts with an
    # interpolation, is code. Source that does not parse is never formatting
    # only. ERB is compared line by line with only the ends of each line
    # trimmed and its <%# %> comments dropped: inside a line a space can be
    # part of a value (class="a b"), and a line starting with # is markup.
    module FormattingChecker
      RUBY = %w[.rb .rake].freeze
      ERB = %w[.erb].freeze
      IGNORED = %i[COMMENT EMBDOC_BEGIN EMBDOC_LINE EMBDOC_END IGNORED_NEWLINE EOF].freeze

      def self.applicable?(path)
        (RUBY + ERB).include?(File.extname(path))
      end

      def self.pure_formatting?(path, before, after)
        return false unless applicable?(path) && before && after

        a = significant(path, before)
        b = significant(path, after)
        !a.nil? && a == b
      end

      def self.significant(path, source)
        ERB.include?(File.extname(path)) ? erb_lines(source) : ruby_tokens(source)
      end

      def self.ruby_tokens(source)
        result = Prism.lex(source)
        return nil unless result.success?

        tokens = result.value.map(&:first).reject { |token| IGNORED.include?(token.type) }
        # A run of newlines is one: a blank line added or removed is layout.
        tokens.chunk_while { |x, y| x.type == :NEWLINE && y.type == :NEWLINE }
              .map { |run| [run.first.type, run.first.type == :NEWLINE ? "\n" : run.first.value] }
      end

      def self.erb_lines(source)
        source.lines.filter_map do |line|
          stripped = line.strip
          next if stripped.empty? || (stripped.start_with?("<%#") && stripped.end_with?("%>"))

          stripped
        end
      end
    end
  end
end
