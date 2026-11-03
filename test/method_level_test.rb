# frozen_string_literal: true

require_relative "test_helper"

# Method-level selection: when every changed line is inside method bodies,
# only the tests that ran those methods are selected.
class MethodLevelTest < Minitest::Test
  include PredictorHelpers

  SOURCE = <<~RUBY
    class Multi
      def a
        1
      end

      def b
        2
      end

      def c(x)
        if x > 1
          :big
        else
          :small
        end
      end
    end
  RUBY

  def setup
    @repo = GitRepo.new
    @repo.write("app/models/multi.rb", SOURCE)
    %w[a b c].each { |n| @repo.write("test/#{n}_test.rb", "# #{n}\n") }
    @repo.commit("base")
    @repo.branch("feature")
    @map = build_map({
                       "test/a_test.rb" => { "files" => ["app/models/multi.rb"] },
                       "test/b_test.rb" => { "files" => ["app/models/multi.rb"] },
                       "test/c_test.rb" => { "files" => ["app/models/multi.rb"] }
                     })
    lines = { "test/a_test.rb" => "1-3", "test/b_test.rb" => "1-2,6-7", "test/c_test.rb" => "1-2,10-12" }
    lines.each { |test, ranges| @map.tests[test]["lines"] = { "app/models/multi.rb" => ranges } }
  end

  def teardown
    @repo.cleanup
  end

  def test_a_change_inside_one_method_selects_the_tests_that_ran_it
    @repo.write("app/models/multi.rb", SOURCE.sub("    2\n", "    3\n"))

    assert_equal ["test/b_test.rb"], predict(@repo, @map).tests
  end

  def test_a_branch_no_test_entered_still_selects_the_callers_of_the_method
    @repo.write("app/models/multi.rb", SOURCE.sub("    else\n", "    elsif x.zero?\n      :zero\n    else\n"))

    assert_equal ["test/c_test.rb"], predict(@repo, @map).tests
  end

  def test_a_class_body_change_falls_back_to_the_file
    @repo.write("app/models/multi.rb", SOURCE.sub("class Multi\n", "class Multi\n  LIMIT = 3\n"))

    assert_equal %w[test/a_test.rb test/b_test.rb test/c_test.rb], predict(@repo, @map).tests
  end

  def test_a_method_signature_change_falls_back_to_the_file
    @repo.write("app/models/multi.rb", SOURCE.sub("def c(x)", "def c(x, y = 0)"))

    assert_equal %w[test/a_test.rb test/b_test.rb test/c_test.rb], predict(@repo, @map).tests
  end

  def test_a_file_that_only_ever_ran_at_load_time_runs_everything
    @repo.write("config/routes.rb", "Rails.application.routes.draw do\n  resources :widgets\nend\n")
    @repo.write("test/first_test.rb", "# first\n")
    @repo.commit("routes")
    @repo.git("checkout", "-q", "main")
    @repo.git("merge", "-q", "feature")
    @repo.git("checkout", "-q", "-b", "more-routes")
    @map.tests["test/first_test.rb"] = { "files" => ["config/routes.rb"], "count" => 1,
                                          "lines" => { "config/routes.rb" => "1-2" } }
    @map.instance_variable_set(:@index, nil)
    @repo.write("config/routes.rb", "Rails.application.routes.draw do\n  resources :widgets\n  resources :gadgets\nend\n")
    p = predict(@repo, @map)

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons, "load-time file: config/routes.rb"
  end

  def test_a_mark_for_a_load_time_file_selects_the_marked_tests_instead
    @repo.write("config/routes.rb", "Rails.application.routes.draw do\nend\n")
    @repo.commit("routes")
    @repo.git("checkout", "-q", "main")
    @repo.git("merge", "-q", "feature")
    @repo.git("checkout", "-q", "-b", "routes-again")
    @map.tests["test/first_test.rb"] = { "files" => ["config/routes.rb"], "count" => 1, "marks" => ["rails:routes"],
                                          "lines" => { "config/routes.rb" => "1" } }
    @map.tests["test/b_test.rb"]["marks"] = ["rails:routes"]
    @map.instance_variable_set(:@index, nil)
    @repo.write("config/routes.rb", "Rails.application.routes.draw do\n  root to: 'home#show'\nend\n")
    @repo.write("test/first_test.rb", "# first\n") unless File.exist?(File.join(@repo.dir, "test/first_test.rb"))
    @repo.commit("first test file")
    @repo.write("config/routes.rb", "Rails.application.routes.draw do\n  root to: 'home#index'\nend\n")
    p = predict(@repo, @map, { "marks" => { "rails:routes" => ["config/routes.rb"] } })

    assert_equal "some", p.mode
    assert_equal %w[test/b_test.rb test/first_test.rb], p.tests
  end

  def test_without_line_data_the_file_is_the_unit
    @map.tests.each_value { |entry| entry.delete("lines") }
    @repo.write("app/models/multi.rb", SOURCE.sub("    2\n", "    3\n"))

    assert_equal %w[test/a_test.rb test/b_test.rb test/c_test.rb], predict(@repo, @map).tests
  end
end

class LineRangesTest < Minitest::Test
  Ranges = Minitest::Crystalball::LineRanges

  def test_round_trip
    assert_equal "1-3,7,9-10", Ranges.encode([3, 1, 2, 7, 9, 10, 2])
    assert_equal [1, 2, 3, 7, 9, 10], Ranges.decode("1-3,7,9-10")
  end

  def test_intersect
    assert Ranges.intersect?("1-3,7", 7..8)
    refute Ranges.intersect?("1-3,7", 4..6)
  end
end
