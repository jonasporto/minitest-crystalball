# frozen_string_literal: true

require_relative "test_helper"

class PredictorTest < Minitest::Test
  include PredictorHelpers

  CONFIG = {
    "full_suite_on" => ["Gemfile.lock"],
    "marks" => { "renderer" => ["vendor/renderer/**"] },
    "unmapped_ok" => ["app/javascript/**"],
    "proxies" => { "vendor/engine/**" => ["app/models/gadget.rb"] },
    "inputs" => { "test/rules/**" => ["test/integration/pages_test.rb"],
                  "data/rules/*.md" => ["test/integration/pages_test.rb#Gen_{path_ident}"] }
  }.freeze

  SCHEMA = <<~RUBY
    ActiveRecord::Schema[8.0].define(version: 1) do
      create_table "gadgets", force: :cascade do |t|
        t.string "name"
      end

      create_table "widgets", force: :cascade do |t|
        t.string "title"
      end
    end
  RUBY

  BOOTED = <<~RUBY
    class Booted
      LIMIT = 3
      def size
        LIMIT + 1
      end
    end
  RUBY

  def setup
    @repo = GitRepo.new
    {
      "app/models/widget.rb" => "class Widget\n  def title = 'w'\nend\n",
      "app/models/gadget.rb" => "class Gadget\n  def size = 1\nend\n",
      "app/views/widgets/show.html.erb" => "<h1><%= @widget.title %></h1>\n",
      "app/javascript/editor.js" => "export const x = 1\n",
      "config/locales/en.yml" => "en:\n  widgets:\n    title: Widget\n  gadgets:\n    title: Gadget\n",
      "test/fixtures/widgets.yml" => "one:\n  title: One\n",
      "db/schema.rb" => SCHEMA,
      "lib/boot_thing.rb" => "BOOT = 1\n",
      "app/models/booted.rb" => BOOTED,
      "vendor/renderer/index.js" => "render()\n",
      "vendor/engine/run.js" => "run()\n",
      "vendor/engine/deep/nested/worker.js" => "work()\n",
      "test/rules/sharing/links.md" => "# Links\n",
      "data/rules/known.md" => "# Known\n",
      "data/rules/unknown.md" => "# Unknown\n",
      "README.md" => "# Readme\n",
      "test/models/widget_test.rb" => "# widget\n",
      "test/models/gadget_test.rb" => "# gadget\n",
      "test/integration/pages_test.rb" => "# pages\n",
      "test/lib/repository_test.rb" => "# repository-wide\n"
    }.each { |path, content| @repo.write(path, content) }
    @repo.commit("base")
    @repo.branch("feature")

    @map = build_map(
      {
        "test/models/widget_test.rb" => { "files" => ["app/models/widget.rb"], "keys" => ["widgets.title"],
                                          "tables" => ["widgets"] },
        "test/models/gadget_test.rb" => { "files" => ["app/models/gadget.rb"] },
        "test/integration/pages_test.rb#Gen_data_rules_known_md" => { "files" => ["app/models/known_rule.rb"] },
        "test/integration/pages_test.rb" => { "templates" => ["app/views/widgets/show.html.erb"],
                                              "marks" => ["renderer"], "files" => ["app/models/booted.rb"] }
      },
      boot_files: ["lib/boot_thing.rb"],
      boot_lines: { "app/models/booted.rb" => [1, 2, 3] }
    )
  end

  def teardown
    @repo.cleanup
  end

  def test_a_mapped_file_selects_only_the_tests_that_executed_it
    @repo.write("app/models/widget.rb", "class Widget\n  def title = 'changed'\nend\n")
    p = predict(@repo, @map, CONFIG)

    assert_equal "some", p.mode
    assert_equal ["test/models/widget_test.rb"], p.tests
  end

  def test_a_changed_test_file_is_selected
    @repo.write("test/models/gadget_test.rb", "# gadget, edited\n")

    assert_equal ["test/models/gadget_test.rb"], predict(@repo, @map, CONFIG).tests
  end

  def test_a_file_the_map_does_not_know_runs_everything
    @repo.write("app/models/brand_new.rb", "class BrandNew; end\n")
    p = predict(@repo, @map, CONFIG)

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons, "not in the map: app/models/brand_new.rb"
    assert_equal 4, p.tests.size
  end

  # A file the map does not know runs its own
  # test when it has one, and everything when it has none.
  def test_with_siblings_a_file_the_map_does_not_know_runs_its_own_test
    @repo.write("app/models/brand_new.rb", "class BrandNew; end\n")
    @repo.write("test/models/brand_new_test.rb", "# brand new\n")
    @repo.write("lib/tools/new_tool.rb", "module NewTool; end\n")
    @repo.write("test/lib/tools/new_tool_test.rb", "# tool\n")
    p = predict(@repo, @map, CONFIG.merge("unmapped" => "siblings"))

    assert_equal "some", p.mode
    assert_includes p.tests, "test/models/brand_new_test.rb"
    assert_includes p.tests, "test/lib/tools/new_tool_test.rb"
    assert_includes p.reasons["test/models/brand_new_test.rb"], "sibling of app/models/brand_new.rb, which the map does not know"
  end

  def test_with_siblings_a_file_with_no_test_of_its_own_still_runs_everything
    @repo.write("app/models/lonely.rb", "class Lonely; end\n")
    @repo.write("app/views/widgets/new.html.erb", "<p>new</p>\n")
    p = predict(@repo, @map, CONFIG.merge("unmapped" => "siblings"))

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons, "not in the map: app/models/lonely.rb"
    assert_includes p.run_all_reasons, "not in the map: app/views/widgets/new.html.erb"
  end

  def test_unmapped_accepts_siblings_and_refuses_anything_else
    assert_equal "siblings", Minitest::Crystalball::Config.new("unmapped" => "siblings")["unmapped"]
    error = assert_raises(ArgumentError) { Minitest::Crystalball::Config.new("unmapped" => "maybe") }
    assert_includes error.message, "run_all or ignore or siblings"
    assert_raises(ArgumentError) { Minitest::Crystalball::Config.new("boot_files" => "siblings") }
  end

  def test_unmapped_ok_files_select_nothing_when_the_map_has_nothing
    @repo.write("app/javascript/editor.js", "export const x = 2\n")
    p = predict(@repo, @map, CONFIG)

    assert_equal "some", p.mode
    assert_empty p.tests
  end

  def test_ignored_files_select_nothing
    @repo.write("README.md", "# Readme, edited\n")

    assert_empty predict(@repo, @map, CONFIG).tests
  end

  def test_full_suite_on_runs_everything
    @repo.write("Gemfile.lock", "GEM\n")
    p = predict(@repo, @map, CONFIG)

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons, "full_suite_on: Gemfile.lock"
  end

  def test_a_boot_file_runs_everything
    @repo.write("lib/boot_thing.rb", "BOOT = 2\n")

    assert_includes predict(@repo, @map, CONFIG).run_all_reasons, "boot file: lib/boot_thing.rb"
  end

  def test_a_method_body_in_a_boot_file_is_mapped_like_any_file
    @repo.write("app/models/booted.rb", BOOTED.sub("LIMIT + 1", "LIMIT + 2"))
    p = predict(@repo, @map, CONFIG)

    assert_equal "some", p.mode
    assert_equal ["test/integration/pages_test.rb"], p.tests
    assert_includes p.notes, "boot file, no boot-time line changed: app/models/booted.rb"
  end

  def test_a_line_that_ran_at_boot_runs_everything
    @repo.write("app/models/booted.rb", BOOTED.sub("LIMIT = 3", "LIMIT = 4"))

    assert_includes predict(@repo, @map, CONFIG).run_all_reasons, "boot file: app/models/booted.rb"
  end

  def test_a_line_inserted_next_to_a_boot_line_runs_everything
    @repo.write("app/models/booted.rb", BOOTED.sub("  LIMIT = 3\n", "  LIMIT = 3\n  MAX = 9\n"))

    assert_equal "all", predict(@repo, @map, CONFIG).mode
  end

  def test_a_formatting_only_change_selects_nothing
    @repo.write("app/models/widget.rb", "# A comment.\nclass Widget\n\n  def title = 'w'\nend\n")
    p = predict(@repo, @map, CONFIG)

    assert_empty p.tests
    assert_includes p.notes, "formatting only: app/models/widget.rb"
  end

  def test_a_changed_translation_selects_the_tests_that_looked_it_up
    @repo.write("config/locales/en.yml", "en:\n  widgets:\n    title: Widgets\n  gadgets:\n    title: Gadget\n")

    assert_equal ["test/models/widget_test.rb"], predict(@repo, @map, CONFIG).tests
  end

  def test_a_translation_nobody_looks_up_selects_nothing
    @repo.write("config/locales/en.yml", "en:\n  widgets:\n    title: Widget\n  gadgets:\n    title: Gadgets\n")
    p = predict(@repo, @map, CONFIG)

    assert_equal "some", p.mode
    assert_empty p.tests
  end

  def test_an_unparseable_locale_file_runs_everything
    @repo.write("config/locales/en.yml", "en:\n  widgets: [unclosed\n")

    assert_equal "all", predict(@repo, @map, CONFIG).mode
  end

  def test_a_fixture_selects_the_tests_that_queried_its_table
    @repo.write("test/fixtures/widgets.yml", "one:\n  title: Uno\n")

    assert_equal ["test/models/widget_test.rb"], predict(@repo, @map, CONFIG).tests
  end

  # A YAML under the fixtures folder that no test queried as a table may be
  # read as a file (test/fixtures/files/…): it is not explained by its name.
  def test_a_fixture_no_test_queried_as_a_table_is_not_explained_by_its_name
    @repo.write("test/fixtures/files/brands/plans.yml", "free:\n  size: 1\n")
    p = predict(@repo, @map, CONFIG)

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons, "not in the map: test/fixtures/files/brands/plans.yml"
  end

  def test_a_schema_change_selects_the_tests_of_the_changed_tables_only
    @repo.write("db/schema.rb", SCHEMA.sub('t.string "title"', "t.string \"title\"\n    t.integer \"rank\""))

    assert_equal ["test/models/widget_test.rb"], predict(@repo, @map, CONFIG).tests
  end

  def test_a_marked_glob_selects_the_tests_carrying_the_mark
    @repo.write("vendor/renderer/index.js", "render(2)\n")

    assert_equal ["test/integration/pages_test.rb"], predict(@repo, @map, CONFIG).tests
  end

  def test_a_proxied_glob_selects_the_tests_that_touched_its_targets
    @repo.write("vendor/engine/run.js", "run(2)\n")

    assert_equal ["test/models/gadget_test.rb"], predict(@repo, @map, CONFIG).tests
  end

  def test_an_explicit_input_wins_over_ignore
    @repo.write("test/rules/sharing/links.md", "# Links, edited again\n")
    p = predict(@repo, @map, CONFIG.merge("ignore" => ["**/*.md"]))

    assert_equal ["test/integration/pages_test.rb"], p.tests
  end

  def test_a_class_unit_is_selected_alone
    @repo.write("app/models/known_rule.rb", "class KnownRule; end\n")
    @repo.commit("known rule")
    @repo.write("app/models/known_rule.rb", "class KnownRule; X = 1; end\n")

    assert_equal ["test/integration/pages_test.rb#Gen_data_rules_known_md"], predict(@repo, @map, CONFIG).tests
  end

  def test_an_input_template_names_the_generated_class
    @repo.write("data/rules/known.md", "# Known, edited\n")

    assert_equal ["test/integration/pages_test.rb#Gen_data_rules_known_md"], predict(@repo, @map, CONFIG).tests
  end

  def test_an_input_template_for_an_unrecorded_class_runs_the_whole_file
    @repo.write("data/rules/unknown.md", "# Unknown, edited\n")

    assert_equal ["test/integration/pages_test.rb"], predict(@repo, @map, CONFIG).tests
  end

  def test_commands_run_whole_files_together_and_classes_filtered
    commands = Minitest::Crystalball::Predictor.commands(
      ["test/a_test.rb", "test/r_test.rb#Rules::One", "test/r_test.rb#Rules::Two", "test/a_test.rb#X"]
    )

    assert_equal ["bin/rails test test/a_test.rb", "bin/rails test test/r_test.rb -n '/^(Rules::One|Rules::Two)#/'"],
                 commands
  end

  def test_attached_files_select_the_tests_that_ran_the_target
    @map.attach!("app/models/gadget.rb", ["vendor/engine/imported.js"])
    @repo.write("vendor/engine/imported.js", "imported()\n")

    assert_equal ["test/models/gadget_test.rb"], predict(@repo, @map, CONFIG.merge("proxies" => {})).tests
  end

  def test_a_trailing_double_star_glob_reaches_nested_files
    @repo.write("vendor/engine/deep/nested/worker.js", "work(2)\n")

    assert_equal ["test/models/gadget_test.rb"], predict(@repo, @map, CONFIG).tests
  end

  def test_an_input_file_selects_the_tests_generated_from_it
    @repo.write("test/rules/sharing/links.md", "# Links, edited\n")

    assert_equal ["test/integration/pages_test.rb"], predict(@repo, @map, CONFIG).tests
  end

  def test_a_template_selects_the_tests_that_rendered_it
    @repo.write("app/views/widgets/show.html.erb", "<h2><%= @widget.title %></h2>\n")

    assert_equal ["test/integration/pages_test.rb"], predict(@repo, @map, CONFIG).tests
  end

  def test_a_renamed_file_is_looked_up_by_its_old_path
    @repo.git("mv", "app/models/gadget.rb", "app/models/gizmo.rb")

    assert_equal ["test/models/gadget_test.rb"], predict(@repo, @map, CONFIG).tests
  end

  def test_always_run_is_added_to_any_selection
    @repo.write("app/models/gadget.rb", "class Gadget\n  def size = 2\nend\n")
    p = predict(@repo, @map, CONFIG.merge("always_run" => ["test/lib/**"]))

    assert_equal ["test/lib/repository_test.rb", "test/models/gadget_test.rb"], p.tests
  end

  def test_too_many_changed_files_runs_everything
    @repo.write("app/models/widget.rb", "class Widget\n  def title = 'x'\nend\n")
    @repo.write("app/models/gadget.rb", "class Gadget\n  def size = 3\nend\n")

    assert_equal "all", predict(@repo, @map, CONFIG.merge("max_changed_files" => 1)).mode
  end

  def test_a_historical_commit_can_be_predicted_without_touching_the_working_tree
    @repo.write("app/models/gadget.rb", "class Gadget\n  def size = 4\nend\n")
    head = @repo.commit("gadget")
    @repo.write("app/models/widget.rb", "class Widget\n  def title = 'uncommitted'\nend\n")

    assert_equal ["test/models/gadget_test.rb"], predict(@repo, @map, CONFIG, head: head).tests
  end
end
