# frozen_string_literal: true

require_relative "test_helper"

# Runs the sample project with recording on, in a subprocess, and reads the map
# it produced.
class RecorderTest < Minitest::Test
  LIB = File.expand_path("../lib", __dir__)
  SAMPLE = File.expand_path("fixtures/sample", __dir__)

  # The project sits under a directory named tmp, as Dir.mktmpdir does on Linux
  # (/tmp/...): the strategies skip a project's own tmp/ and vendor/, never the
  # directories above its root.
  def setup
    @base = Dir.mktmpdir("crystalball")
    @dir = File.join(@base, "tmp", "sample")
    FileUtils.mkdir_p(@dir)
    FileUtils.cp_r("#{SAMPLE}/.", @dir)
    env = { "CRYSTALBALL_RECORD" => "rec", "CRYSTALBALL_FAILURES" => "failures.json", "SAMPLE_FAIL" => "1" }
    script = 'Dir.glob("test/*_test.rb").sort.each { |f| require File.expand_path(f) }'
    @output, @status = Open3.capture2e(env, RbConfig.ruby, "-I", LIB, "-e", script, chdir: @dir)
    @map = Minitest::Crystalball::Map.merge(File.join(@dir, "rec"))

    @resolved_dir = Dir.mktmpdir("crystalball-resolved")
    FileUtils.cp_r("#{SAMPLE}/.", @resolved_dir)
    resolver = 'Minitest::Crystalball.test_file_resolver = ->(_k, _n, _p) { "generated/runner_test.rb" }'
    resolved_script = "require 'minitest/crystalball'; #{resolver}; " + script
    Open3.capture2e(env, RbConfig.ruby, "-I", LIB, "-e", resolved_script, chdir: @resolved_dir)
  end

  def teardown
    FileUtils.rm_rf(@base)
    FileUtils.rm_rf(@resolved_dir)
  end

  def test_each_test_file_maps_to_the_code_it_executed_and_nothing_else
    widget = @map.tests.fetch("test/widget_test.rb")
    gadget = @map.tests.fetch("test/gadget_test.rb")

    assert_includes widget["files"], "lib/widget.rb"
    refute_includes widget["files"], "lib/gadget.rb"
    assert_includes gadget["files"], "lib/gadget.rb"
    refute_includes gadget["files"], "lib/widget.rb"
  end

  def test_lines_run_by_each_test_are_recorded
    widget = @map.tests.fetch("test/widget_test.rb")

    assert_includes Minitest::Crystalball::LineRanges.decode(widget["lines"].fetch("lib/widget.rb")), 5
  end

  def test_files_read_and_marks_are_recorded
    widget = @map.tests.fetch("test/widget_test.rb")

    assert_includes widget["reads"], "config/labels.yml"
    assert_equal ["external"], widget["marks"]
    assert_empty @map.tests.fetch("test/gadget_test.rb")["marks"]
  end

  # The runner's own Dir.glob of the test files happens before any test, so
  # no test carries it.
  def test_directory_listings_are_recorded_as_patterns
    gadget = @map.tests.fetch("test/gadget_test.rb")

    assert_equal ["config/*.yml", "lib/*"], gadget["globs"]
    assert_empty @map.tests.fetch("test/widget_test.rb")["globs"]
  end

  # A data file loaded inside a test is credited to the line that loaded it;
  # one loaded while booting is marked so, since its values can end up
  # anywhere. The test that triggered the load carries it too.
  def test_data_loads_are_recorded_with_the_line_that_loaded_them
    assert_equal({ "sites" => ["lib/catalog.rb:7", "lib/widget.rb:5"], "boot" => [] }, @map.data_loads("config/labels.yml"))
    assert_equal({ "sites" => [], "boot" => ["config/boot.rb:8"] }, @map.data_loads("config/flags.yml"))
    assert_equal "recorded", @map.metadata["data_loads"]
    assert_includes @map.tests.fetch("test/catalog_test.rb")["loads"], "config/labels.yml\tlib/catalog.rb:7"
  end

  def test_a_map_written_and_read_back_keeps_the_data_loads
    path = File.join(@dir, "map.json")
    @map.dump(path)
    back = Minitest::Crystalball::Map.load(path)

    assert_equal @map.data_loads("config/flags.yml"), back.data_loads("config/flags.yml")
    assert_equal @map.load_lines, back.load_lines
    assert_equal "recorded", back.metadata["data_loads"]
  end

  # A helper's module body runs while the test files load, outside any test:
  # those lines are kept apart, since no test carries them. Its method bodies
  # run inside the tests that call them.
  def test_lines_run_while_the_test_files_loaded_are_kept_apart
    helper = "test/support/sample_helper.rb"

    assert_includes @map.load_lines.fetch(helper), 4
    refute_includes @map.load_lines.fetch(helper), 7
    assert_includes Minitest::Crystalball::LineRanges.decode(@map.tests.fetch("test/gadget_test.rb")["lines"].fetch(helper)), 7
    refute_includes @map.load_lines.keys, "config/boot.rb"
  end

  def test_boot_files_are_what_ran_before_the_first_test
    assert_includes @map.boot_files, "config/boot.rb"
    refute_includes @map.boot_files, "lib/widget.rb"
    assert_includes @map.boot_lines.fetch("config/boot.rb"), 4
  end

  def test_the_failures_reporter_names_the_failing_test_file
    failures = JSON.parse(File.read(File.join(@dir, "failures.json"))).fetch("failures")

    refute @status.success?, "the sample has one failing test on purpose:\n#{@output}"
    assert_equal [["test/gadget_test.rb", "GadgetTest#test_failing_on_purpose"]],
                 failures.map { |f| [f["test_file"], f["test"]] }
  end

  # A failure has to be named the way the map names its test, or comparing
  # the two calls every failure of a generated test an escape.
  def test_the_failures_reporter_names_the_test_file_the_way_the_resolver_does
    failures = JSON.parse(File.read(File.join(@resolved_dir, "failures.json"))).fetch("failures")

    assert_equal [["generated/runner_test.rb", "GadgetTest#test_failing_on_purpose"]],
                 failures.map { |f| [f["test_file"], f["test"]] }
  end

  def test_a_resolver_can_name_the_test_file
    resolved = Minitest::Crystalball::Map.merge(File.join(@resolved_dir, "rec"))

    assert_equal ["generated/runner_test.rb"], resolved.tests.keys
  end

def test_the_map_says_what_recording_cost_per_strategy
  cost = @map.metadata.fetch("recording_cost_seconds")

  assert_equal %w[coverage dir_globs file_reads i18n notifications total], cost.keys.sort - ["write"]
  assert_operator cost["total"], :>=, cost.except("total").values.sum - 0.2
  assert(cost.values.all? { |s| s.is_a?(Numeric) && s >= 0 })
end

  def test_counts_every_test
    assert_equal 1, @map.tests.fetch("test/widget_test.rb")["count"]
    assert_equal 3, @map.tests.fetch("test/gadget_test.rb")["count"]
  end
end
