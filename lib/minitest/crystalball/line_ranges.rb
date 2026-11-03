# frozen_string_literal: true

module Minitest
  module Crystalball
    # Line numbers stored compactly: [1, 2, 3, 7] <-> "1-3,7".
    module LineRanges
      def self.encode(numbers)
        sorted = numbers.to_a.sort.uniq
        return "" if sorted.empty?

        ranges = []
        start = prev = sorted.first
        sorted.drop(1).each do |n|
          next prev = n if n == prev + 1

          ranges << (start == prev ? start.to_s : "#{start}-#{prev}")
          start = prev = n
        end
        ranges << (start == prev ? start.to_s : "#{start}-#{prev}")
        ranges.join(",")
      end

      def self.decode(text)
        text.to_s.split(",").flat_map do |part|
          first, last = part.split("-", 2).map(&:to_i)
          last ? (first..last).to_a : [first]
        end
      end

      def self.intersect?(text, range)
        text.to_s.split(",").any? do |part|
          first, last = part.split("-", 2).map(&:to_i)
          last ||= first
          first <= range.end && range.begin <= last
        end
      end
    end
  end
end
