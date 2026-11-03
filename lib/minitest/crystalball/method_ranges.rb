# frozen_string_literal: true

module Minitest
  module Crystalball
    # The body line ranges of the methods (`def`) of a Ruby source, read with
    # Prism. A change whose lines all sit inside method bodies can only affect
    # the tests that ran those methods; anything else (a class body, a `def`
    # line, a block passed at class level) keeps file-level selection.
    module MethodRanges
      def self.available?
        require "prism"
        true
      rescue LoadError
        false
      end

      # [first_body_line..last_body_line] for every multi-line def.
      def self.bodies(source)
        return nil unless available? && source

        result = Prism.parse(source)
        return nil unless result.success?

        ranges = []
        walk(result.value) do |node|
          next unless node.is_a?(Prism::DefNode)

          first = node.location.start_line + 1
          last = node.location.end_line - 1
          ranges << (first..last) if last >= first
        end
        ranges
      end

      # The innermost method body holding each line, or nil when any line is
      # outside every body.
      def self.enclosing(bodies, lines)
        return nil if bodies.nil? || lines.empty?

        lines.map do |line|
          bodies.select { |r| r.cover?(line) }.min_by(&:size) || (return nil)
        end.uniq
      end

      def self.walk(node, &block)
        yield node
        node.compact_child_nodes.each { |child| walk(child, &block) }
      end
    end
  end
end
