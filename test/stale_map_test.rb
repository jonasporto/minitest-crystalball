# frozen_string_literal: true

require_relative "test_helper"

# The map describes the commit it was recorded at. By the time a branch is
# predicted, its base may have moved on: tests added or edited since then are
# not described by the map, and line numbers recorded then may point at other
# lines now.
class StaleMapTest < Minitest::Test
  include PredictorHelpers

  SOURCE = <<~RUBY
    class Multi
      def a
        1
      end

      def b
        2
      end
    end
  RUBY

  def setup
    @repo = GitRepo.new
    @repo.write("app/models/multi.rb", SOURCE)
    @repo.write("app/other.rb", "OTHER = 1\n")
    %w[a b other].each { |n| @repo.write("test/#{n}_test.rb", "# #{n}\n") }
    @recorded = @repo.commit("recorded")
    @map = build_map({
                       "test/a_test.rb" => { "files" => ["app/models/multi.rb"] },
                       "test/b_test.rb" => { "files" => ["app/models/multi.rb"] },
                       "test/other_test.rb" => { "files" => ["app/other.rb"] }
                     })
    @map.tests["test/a_test.rb"]["lines"] = { "app/models/multi.rb" => "1-3" }
    @map.tests["test/b_test.rb"]["lines"] = { "app/models/multi.rb" => "1-2,6-7" }
    @map.metadata["commit"] = @recorded
  end

  def teardown
    @repo.cleanup
  end

  def test_a_test_file_added_after_the_recording_is_selected
    @repo.write("test/new_test.rb", "# exercises app/other.rb, but the map has never seen it\n")
    @repo.commit("a test lands on main")
    @repo.branch("feature")
    @repo.write("app/other.rb", "OTHER = 2\n")

    assert_includes predict(@repo, @map).tests, "test/new_test.rb"
  end

  def test_a_test_file_edited_after_the_recording_is_selected
    @repo.write("test/b_test.rb", "# b, now also exercising app/other.rb\n")
    @repo.commit("a test grows on main")
    @repo.branch("feature")
    @repo.write("app/other.rb", "OTHER = 2\n")

    assert_equal ["test/b_test.rb", "test/other_test.rb"], predict(@repo, @map).tests
  end

  def test_recorded_lines_are_read_against_the_recorded_version_when_the_file_moved
    @repo.write("app/models/multi.rb", "# one\n# two\n# three\n# four\n#{SOURCE}")
    @repo.commit("lines shift on main")
    @repo.branch("feature")
    # Method b's body is line 7 when recorded, line 11 now; recorded line 11
    # is nothing, so reading the shifted number against the map selects nobody.
    @repo.write("app/models/multi.rb", "# one\n# two\n# three\n# four\n#{SOURCE.sub("    2\n", "    3\n")}")

    assert_includes predict(@repo, @map).tests, "test/b_test.rb"
  end

  def test_a_boot_line_that_moved_since_the_recording_still_runs_everything
    @repo.write("config/boot_thing.rb", "X = 1\ndef f\n  1\nend\n")
    @recorded = @repo.commit("recorded with a boot file")
    map = build_map({ "test/a_test.rb" => { "files" => ["config/boot_thing.rb"] } },
                    boot_lines: { "config/boot_thing.rb" => [1, 2, 4] })
    map.metadata["commit"] = @recorded
    @repo.write("config/boot_thing.rb", "# 1\n# 2\n# 3\n# 4\n# 5\nX = 1\ndef f\n  1\nend\n")
    @repo.commit("comments on main")
    @repo.branch("feature")
    @repo.write("config/boot_thing.rb", "# 1\n# 2\n# 3\n# 4\n# 5\nX = 2\ndef f\n  1\nend\n")

    assert_equal "all", predict(@repo, map).mode
  end

  def test_a_map_that_does_not_name_its_commit_runs_everything
    @repo.branch("feature")
    @repo.write("app/other.rb", "OTHER = 2\n")
    @map.metadata.delete("commit")

    prediction = Minitest::Crystalball::Predictor.new(
      map: @map, git: Minitest::Crystalball::Git.new(@repo.dir)
    ).predict(base: "main")

    assert_equal "all", prediction.mode
    assert_match(/commit/, prediction.run_all_reasons.join)
  end

RULES = { "inputs" => { "test/rules/*.md" => ["test/rules_test.rb#Rules::Var_{path_ident}"] } }.freeze

# A rules file is a class of the runner, so the runner file is in the map
# even when that class is not: without the drift, a rule that reached main
# after the recording would never run on a branch that did not touch it.
def test_an_input_added_after_the_recording_runs_what_it_generates
  with_rules_runner
  @repo.write("test/rules/new.md", "# New rule\n")
  @repo.commit("a rule lands on main")
  @repo.branch("feature")
  @repo.write("app/other.rb", "OTHER = 2\n")

  assert_includes predict(@repo, @map, RULES).tests, "test/rules_test.rb"
end

def test_an_input_edited_after_the_recording_runs_its_class
  with_rules_runner
  @repo.write("test/rules/old.md", "# Old rule, with a new example\n")
  @repo.commit("a rule grows on main")
  @repo.branch("feature")
  @repo.write("app/other.rb", "OTHER = 2\n")

  assert_equal ["test/other_test.rb", "test/rules_test.rb#Rules::Var_test_rules_old_md"],
               predict(@repo, @map, RULES).tests
end

  def test_a_map_recorded_at_the_base_selects_as_before
    @repo.branch("feature")
    @repo.write("app/models/multi.rb", SOURCE.sub("    2\n", "    3\n"))

    assert_equal ["test/b_test.rb"], predict(@repo, @map).tests
  end
  private

  def with_rules_runner
    @repo.write("test/rules_test.rb", "# runs test/rules/*.md\n")
    @repo.write("test/rules/old.md", "# Old rule\n")
    @recorded = @repo.commit("rules recorded")
    @map.tests["test/rules_test.rb#Rules::Var_test_rules_old_md"] =
      build_map({ "x" => {} }).tests["x"]
    @map.metadata["commit"] = @recorded
  end
end
