# frozen_string_literal: true

require_relative "test_helper"

class WidgetTest < Minitest::Test
  def test_label
    Minitest::Crystalball.mark("external")
    assert_equal "label: widget", Widget.new.label
  end
end
