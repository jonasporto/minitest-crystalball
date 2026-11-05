# frozen_string_literal: true

require_relative "test_helper"

# A file added (or removed) after the recording: the tests that list its
# directory, and for Ruby under an autoload root the tests of the files that
# name its constant. Anything the map cannot follow still runs everything.
class NewFilesTest < Minitest::Test
  include PredictorHelpers

  CONFIG = { "follow_new_files" => true, "autoload_roots" => ["app/*"] }.freeze

  def setup
    @repo = GitRepo.new
    {
      "app/models/widget.rb" => "class Widget\n  def title = 'w'\nend\n",
      "app/models/gadget.rb" => "class Gadget\n  def size = 1\nend\n",
      "app/assets/stylesheets/base.css" => "body {}\n",
      "config/settings.rb" => "SETTINGS = 1\n",
      "test/models/widget_test.rb" => "# widget\n",
      "test/models/gadget_test.rb" => "# gadget\n",
      "test/lib/stylesheets_test.rb" => "# every stylesheet\n"
    }.each { |path, content| @repo.write(path, content) }
    @repo.commit("base")
    @repo.branch("feature")

    @map = build_map({
      "test/models/widget_test.rb" => { "files" => ["app/models/widget.rb"] },
      "test/models/gadget_test.rb" => { "files" => ["app/models/gadget.rb"] },
      "test/lib/stylesheets_test.rb" => { "globs" => ["app/assets/stylesheets/**/*.css"] }
    })
  end

  def teardown
    @repo.cleanup
  end

  def test_a_new_file_in_a_listed_directory_selects_the_tests_that_list_it
    @repo.write("app/assets/stylesheets/panel/bar.css", ".bar {}\n")
    p = predict(@repo, @map, CONFIG)

    assert_equal "some", p.mode
    assert_equal ["test/lib/stylesheets_test.rb"], p.tests
  end

  def test_a_removed_file_in_a_listed_directory_selects_them_too
    @repo.remove("app/assets/stylesheets/base.css")
    p = predict(@repo, @map, CONFIG)

    assert_equal ["test/lib/stylesheets_test.rb"], p.tests
  end

  def test_a_new_constant_selects_the_tests_of_the_files_that_name_it
    @repo.write("app/models/fence/tail.rb", "module Fence\n  class Tail; end\nend\n")
    @repo.write("app/models/widget.rb", "class Widget\n  def title = Fence::Tail.new\nend\n")
    p = predict(@repo, @map, CONFIG)

    assert_equal "some", p.mode
    assert_equal ["test/models/widget_test.rb"], p.tests
    assert_includes p.reasons["test/models/widget_test.rb"], "touches app/models/widget.rb, which names Tail (app/models/fence/tail.rb)"
  end

  def test_a_file_that_already_named_it_counts_without_changing
    @repo.write("app/models/gadget.rb", "class Gadget\n  def size = defined?(Tail) ? 2 : 1\nend\n")
    @repo.commit("gadget looks for Tail")
    @repo.git("branch", "-f", "main")
    @repo.write("app/models/tail.rb", "class Tail; end\n")

    assert_equal ["test/models/gadget_test.rb"], predict(@repo, @map, CONFIG).tests
  end

  def test_a_test_that_names_it_is_selected
    @repo.write("app/models/tail.rb", "class Tail; end\n")
    @repo.write("test/models/tail_test.rb", "# Tail.new\n")

    assert_equal ["test/models/tail_test.rb"], predict(@repo, @map, CONFIG).tests
  end

  def test_a_constant_nothing_names_runs_everything
    @repo.write("app/models/brand_new.rb", "class BrandNew; end\n")
    p = predict(@repo, @map, CONFIG)

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons, "not in the map: app/models/brand_new.rb"
  end

  def test_a_constant_named_where_no_test_reaches_runs_everything
    @repo.write("config/settings.rb", "SETTINGS = defined?(Tail)\n")
    @repo.commit("settings look for Tail")
    @repo.git("branch", "-f", "main")
    @repo.write("app/models/tail.rb", "class Tail; end\n")
    p = predict(@repo, @map, CONFIG)

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons, "config/settings.rb names Tail (app/models/tail.rb) and no test touched it"
  end

  def test_without_autoload_roots_a_new_ruby_file_runs_everything
    @repo.write("app/models/fence/tail.rb", "module Fence\n  class Tail; end\nend\n")
    @repo.write("app/models/widget.rb", "class Widget\n  def title = Fence::Tail.new\nend\n")
    p = predict(@repo, @map, { "follow_new_files" => true })

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons, "not in the map: app/models/fence/tail.rb"
  end

  def test_switched_off_a_listed_new_file_still_runs_everything
    @repo.write("app/assets/stylesheets/panel/bar.css", ".bar {}\n")
    p = predict(@repo, @map, CONFIG.merge("follow_new_files" => false))

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons, "not in the map: app/assets/stylesheets/panel/bar.css"
  end

  def test_the_constant_comes_from_the_longest_root_the_file_is_in
    @repo.write("app/models/concerns/taggable.rb", "module Taggable; end\n")
    @repo.write("app/models/widget.rb", "class Widget\n  include Taggable\n  def title = 'w'\nend\n")
    roots = { "follow_new_files" => true, "autoload_roots" => ["app/*", "app/*/concerns"] }
    p = predict(@repo, @map, roots)

    assert_equal ["test/models/widget_test.rb"], p.tests
    assert_includes p.notes, "app/models/concerns/taggable.rb: Taggable, named in 1 file(s)"
  end
end
