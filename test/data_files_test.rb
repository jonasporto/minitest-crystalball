# frozen_string_literal: true

require_relative "test_helper"

# A data file (YAML, JSON) read once and kept in memory: line coverage sees
# the read in one test only, so the map cannot say which tests depend on the
# values. The recording keeps the line that loaded each one; a change selects
# the tests that ran the method holding that line. Anything less certain runs
# everything.
class DataFilesTest < Minitest::Test
  include PredictorHelpers

  CONFIG = { "data_files" => ["config/*.yml"] }.freeze
  LOADER = "class Schema\n  def self.definitions\n    @definitions ||= YAML.load_file(\"config/layouts.yml\")\n  end\n\n  " \
           "def self.names = definitions.keys\nend\n"

  def setup
    @repo = GitRepo.new
    {
      "app/models/schema.rb" => LOADER,
      "app/models/other.rb" => "class Other\n  def self.size\n    1\n  end\nend\n",
      "config/layouts.yml" => "grid: {}\n",
      "config/flags.yml" => "fast: true\n",
      "test/models/schema_test.rb" => "# schema\n",
      "test/models/names_test.rb" => "# names\n",
      "test/models/other_test.rb" => "# other\n",
      "test/models/cached_test.rb" => "# cached\n",
      "test/lib/reads_layouts_test.rb" => "# reads the file itself\n"
    }.each { |path, content| @repo.write(path, content) }
    @repo.commit("base")
    @repo.branch("feature")
  end

  def teardown
    @repo.cleanup
  end

  def map(boot: {}, metadata: { "data_loads" => "recorded" })
    build_map({
      "test/models/schema_test.rb" => { "files" => ["app/models/schema.rb"], "lines" => { "app/models/schema.rb" => "3" },
                                        "loads" => ["config/layouts.yml\tapp/models/schema.rb:3"] },
      "test/models/names_test.rb" => { "files" => ["app/models/schema.rb"], "lines" => { "app/models/schema.rb" => "3,6" } },
      # Ran the loader's file after another test filled the cache: never the
      # load line itself.
      "test/models/cached_test.rb" => { "files" => ["app/models/schema.rb"], "lines" => { "app/models/schema.rb" => "6" } },
      "test/models/other_test.rb" => { "files" => ["app/models/other.rb"], "lines" => { "app/models/other.rb" => "3" } },
      "test/lib/reads_layouts_test.rb" => { "reads" => ["config/layouts.yml"] }
    }, boot_data_loads: boot, metadata: metadata)
  end

  # A cache around the load runs its line in the first test only; every test
  # that ran the loader's file reaches the values.
  def test_a_changed_data_file_selects_the_tests_that_ran_the_file_loading_it
    @repo.write("config/layouts.yml", "grid: { gap: 4 }\n")
    p = predict(@repo, map, CONFIG)

    assert_equal "some", p.mode
    assert_equal %w[test/lib/reads_layouts_test.rb test/models/cached_test.rb test/models/names_test.rb test/models/schema_test.rb], p.tests
    assert_includes p.reasons["test/models/cached_test.rb"], "runs app/models/schema.rb, which loads config/layouts.yml (app/models/schema.rb:3)"
  end

  def test_a_data_file_loaded_while_booting_runs_everything
    @repo.write("config/flags.yml", "fast: false\n")
    p = predict(@repo, map(boot: { "config/flags.yml" => ["config/initializers/flags.rb:1"] }), CONFIG)

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons.first, "config/flags.yml is loaded while the app boots (config/initializers/flags.rb:1)"
  end

  def test_a_data_file_nothing_was_seen_loading_runs_everything
    @repo.write("config/flags.yml", "fast: false\n")
    p = predict(@repo, map, CONFIG)

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons, "config/flags.yml is a data file no recorded load reached"
  end

  def test_a_data_file_loaded_outside_a_method_runs_everything
    @repo.write("app/models/schema.rb", "LAYOUTS = YAML.load_file(\"config/layouts.yml\")\n" + LOADER)
    @repo.commit("loaded in the class body")
    @repo.git("branch", "-f", "main")
    @repo.write("config/layouts.yml", "grid: { gap: 4 }\n")
    loads = map.tap { |m| m.tests["test/models/schema_test.rb"]["loads"] = ["config/layouts.yml\tapp/models/schema.rb:1"] }
    p = predict(@repo, loads, CONFIG)

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons, "config/layouts.yml is loaded outside a method (app/models/schema.rb:1)"
  end

  def test_a_recording_that_could_not_see_data_loads_runs_everything
    @repo.write("config/layouts.yml", "grid: { gap: 4 }\n")
    p = predict(@repo, map(metadata: { "data_loads" => "incomplete: Bootsnap::CompileCache::YAML answered first" }), CONFIG)

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons.first, "the recording could not see data loads"
  end

  # Bootsnap's YAML cache sits in front of Psych.load_file once the app boots
  # and answers from its cache without calling it: the recording must say so
  # rather than report no loads. In a subprocess, so this process's Psych
  # stays untouched.
  def test_a_cache_answering_before_the_hook_marks_the_loads_incomplete
    lib = File.expand_path("../lib", __dir__)
    script = <<~RUBY
      require "minitest/crystalball"
      Minitest::Crystalball.watch_data_loads!
      before = Minitest::Crystalball::Strategies::DataLoads.incomplete.inspect
      module Bootsnap; module YAMLCache; def load_file(path, *args, **kwargs) = super; end; end
      Psych.singleton_class.prepend(Bootsnap::YAMLCache)
      puts before, Minitest::Crystalball::Strategies::DataLoads.incomplete
    RUBY
    out, status = Open3.capture2e(RbConfig.ruby, "-I", lib, "-e", script)

    assert status.success?, out
    assert_equal ["nil", "Bootsnap::YAMLCache answered Psych.load_file before the hook"], out.lines.map(&:strip)
  end

  # A digest of every file's bytes (a cache key) reads the file at boot
  # without using any value of it: the site is declared, and its loads do
  # not count, neither at boot nor in a test.
  def test_a_declared_digest_site_does_not_count_as_a_load
    @repo.write("config/layouts.yml", "grid: { gap: 4 }\n")
    boot = { "config/layouts.yml" => ["config/initializers/render_version.rb:41"] }
    p = predict(@repo, map(boot: boot), CONFIG.merge("data_load_sites_ignored" => ["config/initializers/render_version.rb"]))

    assert_equal "some", p.mode
    assert_includes p.tests, "test/models/schema_test.rb"
  end

  # A test file that loads the data file itself is the test that depends on it.
  def test_a_test_file_loading_it_selects_itself
    @repo.write("config/flags.yml", "fast: false\n")
    loads = map.tap { |m| m.tests["test/models/other_test.rb"]["loads"] = ["config/flags.yml\ttest/models/other_test.rb:2"] }
    p = predict(@repo, loads, CONFIG)

    assert_equal "some", p.mode
    assert_equal ["test/models/other_test.rb"], p.tests
    assert_includes p.reasons["test/models/other_test.rb"], "loads config/flags.yml itself (test/models/other_test.rb:2)"
  end

  def test_a_file_outside_data_files_keeps_the_other_rules
    @repo.write("config/layouts.yml", "grid: { gap: 4 }\n")
    p = predict(@repo, map, { "full_suite_on" => ["config/*.yml"] })

    assert_equal "all", p.mode
    assert_includes p.run_all_reasons, "full_suite_on: config/layouts.yml"
  end
end
