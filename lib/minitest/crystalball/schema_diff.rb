# frozen_string_literal: true

module Minitest
  module Crystalball
    # Tables whose definition differs between two versions of a Rails
    # db/schema.rb. (Crystalball's ModifiedSchema does the same with a parser;
    # splitting the dump per create_table block is enough here.) Foreign keys
    # count for the table they are declared on.
    module SchemaDiff
      TABLE_START = /^(\s*)create_table\s+"([^"]+)"/
      FOREIGN_KEY = /^\s*add_foreign_key\s+"([^"]+)"/

      def self.changed_tables(before, after)
        old = tables(before)
        new = tables(after)
        (old.keys | new.keys).reject { |table| old[table] == new[table] }
      end

      def self.tables(source)
        blocks = Hash.new { |h, k| h[k] = +"" }
        current = nil
        closing = nil
        source.to_s.each_line do |line|
          if current
            blocks[current] << line.strip << "\n"
            current = nil if line.match?(closing)
          elsif (start = TABLE_START.match(line))
            current = start[2]
            closing = /^#{start[1]}end\s*$/
            blocks[current] << line.strip << "\n"
          elsif (fk = FOREIGN_KEY.match(line))
            blocks[fk[1]] << line.strip << "\n"
          end
        end
        blocks.to_h
      end
    end
  end
end
