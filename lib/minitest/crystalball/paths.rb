# frozen_string_literal: true

module Minitest
  module Crystalball
    # Turns absolute paths into paths relative to the project root, and drops
    # what lives outside it (gems, the standard library, temporary files).
    class Paths
      IGNORED_PREFIXES = %w[tmp/ log/ coverage/ node_modules/ .git/ vendor/bundle/].freeze

      attr_reader :root

      def initialize(root)
        @root = File.expand_path(root)
        @prefix = "#{@root}/"
      end

      def relative(path)
        return nil if path.nil?

        absolute = File.expand_path(path.to_s, root)
        return nil unless absolute.start_with?(@prefix)

        rel = absolute.delete_prefix(@prefix)
        return nil if IGNORED_PREFIXES.any? { |p| rel.start_with?(p) }

        rel
      end
    end
  end
end
