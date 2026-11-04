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
    recorded(@repo, build_map({ "test/a_test.rb" => { "files" => ["app/a.rb"] } })).dump(@map_path)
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

  def test_compare_counts_a_failing_class_as_selected_when_its_whole_file_was
    prediction = File.join(@repo.dir, "prediction.json")
    failures = File.join(@repo.dir, "failures.json")
    File.write(prediction, JSON.generate("mode" => "some", "tests" => ["test/gen_test.rb"], "universe_size" => 2))
    File.write(failures, JSON.generate("failures" => [{ "test_file" => "test/gen_test.rb#Gen_a", "test" => "Gen_a#test_x" }]))
    code, out, = cli("compare", "--prediction", prediction, "--failures", failures)

    assert_equal 0, code, out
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

  def test_ledger_summarizes_runs_and_lists_escapes
    ledger = File.join(@repo.dir, "ledger.jsonl")
    File.write(ledger, [
      { "at" => "t1", "branch" => "a", "head" => "1", "mode" => "all", "selected" => 2, "universe" => 2,
        "failures" => 0, "escapes" => [] },
      { "at" => "t2", "branch" => "b", "head" => "2", "mode" => "some", "selected" => 1, "universe" => 2,
        "failures" => 1, "escapes" => [{ "test_file" => "test/b_test.rb", "test" => "B#test_x" }] }
    ].map { |r| JSON.generate(r) }.join("\n"))
    code, out, = cli("ledger", ledger)
    summary = JSON.parse(out)

    assert_equal 1, code
    assert_equal [2, 1, 1], summary.values_at("runs", "selective_runs", "failures")
    assert_equal ["test/b_test.rb"], summary["escapes"].map { |e| e["test_file"] }
  end

def test_compare_names_the_failing_tests_and_how_many_files_changed
  prediction = File.join(@repo.dir, "prediction.json")
  failures = File.join(@repo.dir, "failures.json")
  File.write(prediction, JSON.generate("mode" => "some", "tests" => ["test/a_test.rb"], "universe_size" => 2,
                                       "changes" => [{ "path" => "app/a.rb" }]))
  File.write(failures, JSON.generate("failures" => [{ "test_file" => "test/a_test.rb", "test" => "A#test_x" },
                                                    { "test_file" => "test/a_test.rb", "test" => "A#test_y" }]))
  _, out, = cli("compare", "--prediction", prediction, "--failures", failures)

  assert_equal [["test/a_test.rb"], 1], JSON.parse(out).values_at("failing", "changed_files")
end

def write_ledger(rows)
  File.join(@repo.dir, "ledger.jsonl").tap { |path| File.write(path, rows.map { |r| JSON.generate(r) }.join("\n")) }
end

def run_row(at, branch, mode: "some", failing: [], escapes: [], changed: 3, reasons: [])
  { "at" => at, "branch" => branch, "head" => "abc", "mode" => mode, "selected" => 1, "universe" => 4,
    "changed_files" => changed, "failures" => failing.size, "failing" => failing,
    "escapes" => escapes.map { |t| { "test_file" => t, "test" => "#{t}#x" } }, "run_all_reasons" => reasons }
end

def test_ledger_triages_escapes_the_way_gitlab_does_and_fails_only_on_unexplained_ones
  ledger = write_ledger([
    run_row("2026-11-04T01:00:00Z", "a", failing: ["test/c_test.rb"], escapes: ["test/c_test.rb"], changed: 0),
    run_row("2026-11-04T02:00:00Z", "b", failing: ["test/d_test.rb"], escapes: ["test/d_test.rb"]),
    { "kind" => "main", "at" => "2026-11-04T04:00:00Z", "branch" => "main", "mode" => "all",
      "failures" => 1, "failing" => ["test/d_test.rb"], "escapes" => [] },
    run_row("2026-11-04T03:00:00Z", "c", failing: %w[test/e_test.rb test/a_test.rb], escapes: ["test/e_test.rb"]),
    run_row("2026-11-04T05:00:00Z", "d", mode: "all", failing: ["test/e_test.rb"], reasons: ["not in the map: x.rb"])
  ])
  code, out, = cli("ledger", ledger)
  summary = JSON.parse(out)
  triage = summary["escapes"].to_h { |e| [e["test_file"], e["triage"]] }

  assert_equal "empty diff: the change touched no file", triage["test/c_test.rb"]
  assert_equal "also failed on main", triage["test/d_test.rb"]
  assert_equal "also failed on another branch (d)", triage["test/e_test.rb"]
  assert_equal [0, 0, 4], [code, summary["unexplained_escapes"], summary["runs"]]
end

# A miss someone traced by hand (a selector bug since fixed, a flaky test
# measured green alone) is written down beside the runs, as GitLab does with
# the misses it triages: the escape keeps its run, and only the head and the
# test it names take the explanation.
def test_ledger_takes_a_written_triage_for_the_escape_it_names
  ledger = write_ledger([
    run_row("2026-11-04T01:00:00Z", "a", failing: ["test/f_test.rb"], escapes: ["test/f_test.rb"]),
    run_row("2026-11-04T02:00:00Z", "b", failing: ["test/f_test.rb"], escapes: ["test/f_test.rb"]).merge("head" => "def"),
    { "kind" => "triage", "at" => "2026-11-04T06:00:00Z", "head" => "abc", "test_file" => "test/f_test.rb",
      "triage" => "fixed in the selector: an input added after the recording" }
  ])
  code, out, = cli("ledger", ledger)
  summary = JSON.parse(out)

  assert_equal ["written: fixed in the selector: an input added after the recording", "unexplained"],
               summary["escapes"].map { |e| e["triage"] }
  assert_equal [1, 1, 2], [code, summary["unexplained_escapes"], summary["runs"]]
end

def test_ledger_reports_recall_and_the_fallback_rate
  ledger = write_ledger([
    run_row("2026-11-04T01:00:00Z", "a", failing: %w[test/a_test.rb test/b_test.rb], escapes: ["test/b_test.rb"]),
    run_row("2026-11-04T02:00:00Z", "b", failing: ["test/b_test.rb"], escapes: ["test/b_test.rb"]),
    run_row("2026-11-04T03:00:00Z", "c"),
    run_row("2026-11-04T04:00:00Z", "d", mode: "all", reasons: ["not in the map: x.rb"])
  ])
  code, out, = cli("ledger", ledger)
  summary = JSON.parse(out)

  assert_equal({ "selective_runs_with_failures" => 2, "caught" => 1, "share" => 0.5 }, summary["recall"])
  assert_equal({ "runs" => 1, "share" => 0.25, "reasons" => { "not in the map" => 1 } }, summary["fallback"])
  assert_equal 1, code, "the escape on b has no other explanation"
end

  def test_an_unknown_setting_is_an_error
    File.write(File.join(@repo.dir, ".crystalball.yml"), "test_glob: [x]\n")
    code, _out, err = cli("predict", "--map", @map_path, "--base", "main")

    assert_equal 2, code
    assert_includes err, "unknown setting(s)"
  end
end
