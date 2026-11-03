# frozen_string_literal: true

require_relative "test_helper"

# The test helper loads the predictor itself, so whether the entry point
# reaches it can only be seen in a fresh process.
class EntryPointTest < Minitest::Test
  LIB = File.expand_path("../lib", __dir__)

  def test_the_entry_point_reaches_the_prediction_side
    out, err, status = Open3.capture3(
      RbConfig.ruby, "-I", LIB, "-rminitest/crystalball", "-e",
      'puts Minitest::Crystalball::Predictor.commands(["test/a_test.rb"]); p Minitest::Crystalball::Map'
    )

    assert status.success?, err
    assert_equal "bin/rails test test/a_test.rb\nMinitest::Crystalball::Map\n", out
  end
end
