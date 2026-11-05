# frozen_string_literal: true

require_relative "test_helper"

class GadgetTest < Minitest::Test
  def test_size
    assert_equal 3, Gadget.new.size
  end

  def test_lists_what_it_checks
    assert_includes Dir.glob("config/*.yml"), "config/labels.yml"
    assert_includes Dir.children(File.join(ROOT, "lib")), "gadget.rb"
  end

  def test_failing_on_purpose
    flunk "expected failure" if ENV["SAMPLE_FAIL"]
    assert true
  end
end
