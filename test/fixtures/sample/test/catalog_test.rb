# frozen_string_literal: true

require_relative "test_helper"

class CatalogTest < Minitest::Test
  def test_labels
    assert_equal "widget", Catalog.labels["label"]
  end
end
