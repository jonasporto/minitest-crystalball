# frozen_string_literal: true

require "yaml"

module Minitest
  module Crystalball
    # Translation keys whose value differs between two versions of a locale
    # file, without the locale prefix ("pages.share.title"). Added, removed
    # and changed keys all count. Raises on YAML that cannot be parsed, which
    # the predictor turns into "run everything".
    module LocaleDiff
      def self.changed_keys(before, after)
        old = flatten(parse(before))
        new = flatten(parse(after))
        (old.keys | new.keys).reject { |key| old[key] == new[key] }.map { |key| strip_locale(key) }.uniq
      end

      def self.parse(source)
        return {} if source.nil? || source.strip.empty?

        YAML.safe_load(source, aliases: true) || {}
      end

      def self.flatten(tree, prefix = nil, out = {})
        case tree
        when Hash
          tree.each { |key, value| flatten(value, [prefix, key].compact.join("."), out) }
        else
          out[prefix.to_s] = tree
        end
        out
      end

      # The first segment of a Rails locale file is the locale itself.
      def self.strip_locale(key)
        key.split(".", 2)[1] || key
      end
    end
  end
end
