# frozen_string_literal: true

require_relative "test_helper"

# Lines that ran while the test files loaded (a helper's module body, a
# `setup do` registered at include time, a constant) belong to no test: a
# change to one can reach any test that loaded the file, so it runs
# everything. A change inside a method body selects the tests that ran it.
class LoadLinesTest < Minitest::Test
  include PredictorHelpers

  CONFIG = { "load_line_files" => ["test/support/**"] }.freeze

  HELPER = "module Helper\n  LIMIT = 3\n\n  def limited(list)\n    list.first(LIMIT)\n  end\nend\n"

  def setup
    @repo = GitRepo.new
    @repo.write("test/support/helper.rb", HELPER)
    @repo.write("test/models/a_test.rb", "# uses limited\n")
    @repo.write("test/models/b_test.rb", "# includes Helper, never calls it\n")
    @repo.commit("base")
    @repo.branch("feature")
    @map = build_map({
      "test/models/a_test.rb" => { "files" => ["test/support/helper.rb"], "lines" => { "test/support/helper.rb" => "5" } },
      "test/models/b_test.rb" => {}
    }, load_lines: { "test/support/helper.rb" => [1, 2, 4] })
  end

  def teardown
    @repo.cleanup
  end

  def test_a_change_to_a_line_that_ran_while_loading_runs_everything
    @repo.write("test/support/helper.rb", HELPER.sub("LIMIT = 3", "LIMIT = 4"))
    p = predict(@repo, @map, CONFIG)

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons, "load-time line of test/support/helper.rb: it ran while the test files loaded, outside any test"
  end

  def test_a_change_inside_a_method_selects_the_tests_that_ran_it
    @repo.write("test/support/helper.rb", HELPER.sub("list.first(LIMIT)", "list.first(LIMIT).compact"))
    p = predict(@repo, @map, CONFIG)

    assert_equal "some", p.mode
    assert_equal ["test/models/a_test.rb"], p.tests
  end

  # An application file's class body loads while the test files load too; it
  # keeps the map's own rules unless load_line_files names it.
  def test_a_file_outside_load_line_files_keeps_the_maps_rules
    @repo.write("test/support/helper.rb", HELPER.sub("LIMIT = 3", "LIMIT = 4"))
    p = predict(@repo, @map)

    refute_includes p.run_all_reasons.to_a, "load-time line of test/support/helper.rb: it ran while the test files loaded, outside any test"
  end

  def test_switched_off_with_boot_files_ignore
    @repo.write("test/support/helper.rb", HELPER.sub("LIMIT = 3", "LIMIT = 4"))
    p = predict(@repo, @map, CONFIG.merge("boot_files" => "ignore"))

    refute_includes p.run_all_reasons.to_a, "load-time line of test/support/helper.rb: it ran while the test files loaded, outside any test"
  end
end
