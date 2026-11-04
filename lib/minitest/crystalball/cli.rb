# frozen_string_literal: true

require "json"
require "optparse"
require "time"
require_relative "version"
require_relative "map"
require_relative "config"
require_relative "git"
require_relative "predictor"

module Minitest
  module Crystalball
    # minitest-crystalball merge | predict | compare | stats
    class CLI
      USAGE = <<~TEXT
        Usage: minitest-crystalball <command> [options]

          merge DIR [--out map.json] [--attach TARGET=LISTFILE]
                                               join a recording into a map; --attach adds the
                                               files listed in LISTFILE to every test that ran TARGET
          predict --map map.json [options]    print the test files a change can affect
            --base REF      branch the change goes into (default: origin/main)
            --head REV      a commit instead of the working tree
            --config PATH   settings (default: .crystalball.yml)
            --also FILE     add a test file regardless (repeatable)
            --format F      paths (default), json, explain or commands
            --runner CMD    the test command for --format commands (default: bin/rails test)
          compare --prediction P --failures F  list failing tests the prediction missed
          stats --map map.json                 size of a map
          ledger FILE                          summarize a shadow-mode ledger (one JSON row per run)
          replay --map map.json [--merges N] [--branch B] [--config PATH] [--unmapped ignore]
                                               predict each of the last N merges on B; summary
      TEXT

      def self.start(argv, out: $stdout, err: $stderr)
        new(out: out, err: err).run(argv)
      end

      def initialize(out:, err:)
        @out = out
        @err = err
      end

      def run(argv)
        command = argv.shift
        case command
        when "merge" then merge(argv)
        when "predict" then predict(argv)
        when "compare" then compare(argv)
        when "stats" then stats(argv)
        when "replay" then replay(argv)
        when "ledger" then ledger(argv)
        when "version", "--version" then @out.puts(VERSION) || 0
        else
          @err.puts(USAGE)
          command.nil? || %w[help --help -h].include?(command) ? 0 : 2
        end
      rescue ArgumentError, Git::Error, OptionParser::ParseError, Errno::ENOENT => e
        @err.puts("minitest-crystalball: #{e.message}")
        2
      end

      private

      def merge(argv)
        out_path = "crystalball-map.json"
        attachments = []
        OptionParser.new do |o|
          o.on("--out PATH") { |v| out_path = v }
          o.on("--attach TARGET=LIST") { |v| attachments << v.split("=", 2) }
        end.parse!(argv)
        dir = argv.shift or raise ArgumentError, "merge needs the recording directory"
        commit = (Git.new.rev_parse("HEAD") rescue nil)
        map = Map.merge(dir, "commit" => commit, "created_at" => Time.now.utc.iso8601)
        attachments.each do |target, list|
          raise ArgumentError, "--attach needs TARGET=LISTFILE" unless target && list

          map.attach!(target, File.readlines(list, chomp: true).map(&:strip).reject(&:empty?))
        end
        map.dump(out_path)
        @out.puts("#{map.tests.size} test files, #{map.boot_files.size} boot files -> #{out_path}")
        if (cost = map.metadata["recording_cost_seconds"])
          @out.puts("recording cost (seconds over all workers): " + cost.map { |name, s| "#{name} #{s}" }.join(", "))
        end
        0
      end

      def predict(argv)
        opts = { base: "origin/main", head: nil, config: ".crystalball.yml", also: [], format: "paths", map: nil }
        OptionParser.new do |o|
          o.on("--map PATH") { |v| opts[:map] = v }
          o.on("--base REF") { |v| opts[:base] = v }
          o.on("--head REV") { |v| opts[:head] = v }
          o.on("--config PATH") { |v| opts[:config] = v }
          o.on("--also FILE") { |v| opts[:also] << v }
          o.on("--format F", %w[paths json explain commands]) { |v| opts[:format] = v }
          o.on("--runner CMD") { |v| opts[:runner] = v }
        end.parse!(argv)
        raise ArgumentError, "predict needs --map" unless opts[:map]

        prediction = Predictor.new(map: Map.load(opts[:map]), config: Config.load(opts[:config]))
                              .predict(base: opts[:base], head: opts[:head], also: opts[:also])
        case opts[:format]
        when "json" then @out.puts(JSON.pretty_generate(prediction.to_h))
        when "explain" then explain(prediction)
        when "commands"
          runner = opts[:runner] || "bin/rails test"
          @out.puts(prediction.run_all? ? runner : Predictor.commands(prediction.tests, runner: runner))
        else @out.puts(prediction.tests)
        end
        0
      end

      def explain(prediction)
        @out.puts("mode: #{prediction.mode} (#{prediction.tests.size} of #{prediction.universe_size} test files)")
        prediction.run_all_reasons.each { |r| @out.puts("  run all: #{r}") }
        prediction.reasons.sort.each { |test, reasons| @out.puts("  #{test}  <- #{reasons.first(3).join('; ')}") }
        prediction.notes.each { |n| @out.puts("  note: #{n}") }
      end

      def compare(argv)
        opts = {}
        OptionParser.new do |o|
          o.on("--prediction PATH") { |v| opts[:prediction] = v }
          o.on("--failures PATH") { |v| opts[:failures] = v }
        end.parse!(argv)
        raise ArgumentError, "compare needs --prediction and --failures" unless opts[:prediction] && opts[:failures]

        prediction = JSON.parse(File.read(opts[:prediction]))
        failures = JSON.parse(File.read(opts[:failures])).fetch("failures")
        selected = prediction.fetch("tests")
        # A failing class (file#Class) is covered by its own unit or its whole file.
        covered = ->(unit) { selected.include?(unit) || selected.include?(Predictor.file_of(unit)) }
        escapes = prediction["mode"] == "all" ? [] : failures.reject { |f| covered.call(f["test_file"]) }
        @out.puts(JSON.pretty_generate(
          "mode" => prediction["mode"], "selected" => selected.size, "universe" => prediction["universe_size"],
          "changed_files" => prediction["changes"]&.size, "failures" => failures.size,
          "failing" => failures.map { |f| f["test_file"] }.uniq.sort, "escapes" => escapes
        ))
        escapes.empty? ? 0 : 1
      end

      # What the predictor would have selected for past merges: each merge
      # commit against its first parent. With --unmapped ignore it shows the
      # structural "run everything" causes (boot files, full_suite_on) alone.
      def replay(argv)
        opts = { merges: 100, branch: "HEAD", config: ".crystalball.yml", map: nil, unmapped: nil, out: nil }
        OptionParser.new do |o|
          o.on("--map PATH") { |v| opts[:map] = v }
          o.on("--merges N", Integer) { |v| opts[:merges] = v }
          o.on("--branch REF") { |v| opts[:branch] = v }
          o.on("--config PATH") { |v| opts[:config] = v }
          o.on("--unmapped POLICY", %w[run_all ignore]) { |v| opts[:unmapped] = v }
          o.on("--out PATH") { |v| opts[:out] = v }
        end.parse!(argv)
        raise ArgumentError, "replay needs --map" unless opts[:map]

        git = Git.new
        config = Config.load(opts[:config])
        config = Config.new(config.to_h.merge("unmapped" => opts[:unmapped])) if opts[:unmapped]
        map = Map.load(opts[:map])
        weight = ->(files) { files.sum { |t| map.tests.dig(t, "count") || 1 } }
        predictor = Predictor.new(map: map, config: config, git: git)
        merges = git.merge_commits(opts[:branch], opts[:merges])
        rows = merges.map do |sha|
          p = predictor.predict(base: "#{sha}^1", head: sha)
          universe = git.files(sha).select { |f| config.match?("test_globs", f) }
          { "merge" => sha[0, 10], "mode" => p.mode, "selected" => p.tests.size, "universe" => p.universe_size,
            "selected_tests" => weight.call(p.tests), "universe_tests" => weight.call(universe),
            "changed" => p.changes.size, "run_all_reasons" => p.run_all_reasons, "tests" => p.run_all? ? [] : p.tests,
            "reasons" => p.reasons.values.flatten.map { |r| r.split(" ").first }.tally }
        end
        File.write(opts[:out], rows.map { |r| JSON.generate(r) }.join("\n") + "\n") if opts[:out]
        @out.puts(JSON.pretty_generate(replay_summary(rows)))
        0
      end

      def replay_summary(rows)
        some = rows.select { |r| r["mode"] == "some" }
        fractions = some.map { |r| r["universe"].zero? ? 0 : r["selected"].fdiv(r["universe"]) }.sort
        causes = rows.flat_map { |r| r["run_all_reasons"].map { |reason| reason.split(":").first } }.tally
        {
          "merges" => rows.size, "run_all" => rows.size - some.size, "selective" => some.size,
          "selected_share_median" => fractions.empty? ? nil : fractions[fractions.size / 2].round(4),
          "selected_share_p90" => fractions.empty? ? nil : fractions[(fractions.size * 0.9).floor.clamp(0, fractions.size - 1)].round(4),
          "share_of_test_runs_skipped" => rows.empty? ? nil : (1 - rows.sum { |r| r["selected"] }.fdiv(rows.sum { |r| r["universe"] }.nonzero? || 1)).round(4),
          "share_of_tests_skipped" => rows.empty? ? nil : (1 - rows.sum { |r| r["selected_tests"].to_i }.fdiv(rows.sum { |r| r["universe_tests"].to_i }.nonzero? || 1)).round(4),
          "run_all_causes" => causes.sort_by { |_, n| -n }.to_h
        }
      end

      # Shadow-mode ledger: one row per full run with what the prediction
      # selected and what failed. A row whose "kind" is "main" is a whole run on
      # the main branch (nothing under test): it counts in no metric and serves
      # only to explain escapes; so does a "triage" row, an escape traced by hand
      # (its head, its test_file, and what was found). Reports, as GitLab does
      # for its selector, the
      # recall (selective runs with failures whose selection held at least one
      # failing test), the fallback rate (runs that selected everything) and the
      # median share selected. Each escape is triaged; exits 1 only when an
      # escape stays unexplained.
      def ledger(argv)
        path = argv.shift or raise ArgumentError, "ledger needs the ledger file"
        all_rows = File.readlines(path).map(&:strip).reject(&:empty?).map { |line| JSON.parse(line) }
        rows = all_rows.reject { |r| %w[main triage].include?(r["kind"]) }
        some = rows.select { |r| r["mode"] == "some" }
        escapes = rows.flat_map do |r|
          r.fetch("escapes", []).map do |e|
            e.merge("run" => r.values_at("at", "branch", "head").join(" "), "triage" => triage(e, r, all_rows))
          end
        end
        shares = some.map { |r| r["universe"].to_i.zero? ? 0 : r["selected"].fdiv(r["universe"]) }.sort
        failed = some.select { |r| r["failures"].to_i.positive? }
        caught = failed.count { |r| r["failures"].to_i > r.fetch("escapes", []).size }
        fallback = rows.reject { |r| r["mode"] == "some" }
        unexplained = escapes.count { |e| e["triage"] == "unexplained" }
        @out.puts(JSON.pretty_generate(
          "runs" => rows.size, "selective_runs" => some.size,
          "runs_with_failures" => rows.count { |r| r["failures"].to_i.positive? },
          "failures" => rows.sum { |r| r["failures"].to_i },
          "selected_share_median" => shares.empty? ? nil : shares[shares.size / 2].round(4),
          "recall" => { "selective_runs_with_failures" => failed.size, "caught" => caught,
                        "share" => failed.empty? ? nil : caught.fdiv(failed.size).round(4) },
          "fallback" => { "runs" => fallback.size, "share" => rows.empty? ? nil : fallback.size.fdiv(rows.size).round(4),
                          "reasons" => fallback.map { |r| r.fetch("run_all_reasons", []).first.to_s.split(":").first }
                                               .tally.sort_by { |_, n| -n }.to_h },
          "unexplained_escapes" => unexplained, "escapes" => escapes
        ))
        unexplained.zero? ? 0 : 1
      end

      TRIAGE_WINDOW = 48 * 3600

      # Why an escape is not the selector's, in GitLab's order of checks, or
      # "unexplained": the change touched nothing; the same test also failed in a
      # whole run on main, or on another branch, within two days. Another branch
      # explains it only where the test failed without escaping there (selected,
      # or a run of everything): two branches that both miss one test would
      # otherwise explain each other and hide a real miss. Last, a triage row
      # written for that head and test.
      def triage(escape, row, rows)
        return "empty diff: the change touched no file" if row["changed_files"] == 0

        unit = escape["test_file"].to_s
        near = rows.reject { |r| r.equal?(row) }.select { |r| failed_tests(r).include?(unit) && within_window?(r, row) }
        return "also failed on main" if near.any? { |r| r["kind"] == "main" }

        other = near.find { |r| r["branch"] != row["branch"] }
        return "also failed on another branch (#{other["branch"]})" if other

        written = rows.find { |r| r["kind"] == "triage" && r["head"] == row["head"] && r["test_file"] == unit }
        written ? "written: #{written["triage"]}" : "unexplained"
      end

      # The tests a row saw fail without escaping its selection.
      def failed_tests(row)
        row.fetch("failing", []).to_set - row.fetch("escapes", []).map { |e| e["test_file"] }
      end

      def within_window?(a, b)
        ta = (Time.iso8601(a["at"].to_s) rescue nil)
        tb = (Time.iso8601(b["at"].to_s) rescue nil)
        ta.nil? || tb.nil? || (ta - tb).abs <= TRIAGE_WINDOW
      end

      def stats(argv)
        path = nil
        OptionParser.new { |o| o.on("--map PATH") { |v| path = v } }.parse!(argv)
        raise ArgumentError, "stats needs --map" unless path

        map = Map.load(path)
        counts = Map::KINDS.to_h { |k| [k, map.tests.values.sum { |e| e.fetch(k, []).size }] }
        @out.puts(JSON.pretty_generate(
          "test_files" => map.tests.size, "tests" => map.tests.values.sum { |e| e["count"].to_i },
          "boot_files" => map.boot_files.size, "dependencies" => counts, "metadata" => map.metadata
        ))
        0
      end
    end
  end
end
