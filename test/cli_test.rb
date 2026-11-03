# frozen_string_literal: true

require_relative "test_helper"
require "stringio"
require "minitest/crystalball/cli"

class CLITest < Minitest::Test
  include PredictorHelpers

  def setup
    @repo = GitRepo.new
    @repo.write("app/a.rb", "A = 1\n")
    @repo.write("test/a_test.rb", "# a\n")
    @repo.write("test/b_test.rb", "# b\n")
    @repo.commit("base")
    @repo.branch("feature")
    @map_path = File.join(@repo.dir, "map.json")
    build_map({ "test/a_test.rb" => { "files" => ["app/a.rb"] } }).dump(@map_path)
    File.write(File.join(@repo.dir, ".git", "info", "exclude"), "map.json\n*.json\n")
  end

  def teardown
    @repo.cleanup
  end

  def cli(*args)
    out = StringIO.new
    err = StringIO.new
    code = Dir.chdir(@repo.dir) { Minitest::Crystalball::CLI.start(args, out: out, err: err) }
    [code, out.string, err.string]
  end

  def test_predict_prints_the_selected_test_files
    @repo.write("app/a.rb", "A = 2\n")
    code, out, = cli("predict", "--map", @map_path, "--base", "main")

    assert_equal 0, code
    assert_equal "test/a_test.rb\n", out
  end

  def test_compare_exits_non_zero_on_an_escape
    prediction = File.join(@repo.dir, "prediction.json")
    failures = File.join(@repo.dir, "failures.json")
    File.write(prediction, JSON.generate("mode" => "some", "tests" => ["test/a_test.rb"], "universe_size" => 2))
    File.write(failures, JSON.generate("failures" => [{ "test_file" => "test/b_test.rb", "test" => "B#test_x" }]))
    code, out, = cli("compare", "--prediction", prediction, "--failures", failures)

    assert_equal 1, code
    assert_equal ["test/b_test.rb"], JSON.parse(out)["escapes"].map { |e| e["test_file"] }
  end

  def test_replay_summarizes_past_merges
    @repo.git("checkout", "-q", "main")
    @repo.git("checkout", "-q", "-b", "topic")
    @repo.write("app/a.rb", "A = 3\n")
    @repo.commit("topic")
    @repo.git("checkout", "-q", "main")
    @repo.git("merge", "-q", "--no-ff", "topic", "-m", "merge topic")
    code, out, = cli("replay", "--map", @map_path, "--merges", "5")
    summary = JSON.parse(out)

    assert_equal 0, code
    assert_equal 1, summary["merges"]
    assert_equal 1, summary["selective"]
    assert_equal 0.5, summary["selected_share_median"]
  end

  def test_an_unknown_setting_is_an_error
    File.write(File.join(@repo.dir, ".crystalball.yml"), "test_glob: [x]\n")
    code, _out, err = cli("predict", "--map", @map_path, "--base", "main")

    assert_equal 2, code
    assert_includes err, "unknown setting(s)"
  end
end
