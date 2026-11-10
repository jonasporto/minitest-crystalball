# frozen_string_literal: true

require "set"
require_relative "config"
require_relative "git"
require_relative "map"
require_relative "formatting_checker"
require_relative "locale_diff"
require_relative "schema_diff"
require_relative "method_ranges"

module Minitest
  module Crystalball
    # Picks the test files a change can affect. The rule throughout: when the
    # map cannot explain a change, select more (or everything), never less.
    class Predictor
      Prediction = Struct.new(:mode, :base, :head, :tests, :reasons, :run_all_reasons, :notes, :changes,
                              :universe_size, keyword_init: true) do
        def run_all? = mode == "all"

        def to_h
          {
            "mode" => mode, "base" => base, "head" => head, "tests" => tests,
            "reasons" => reasons, "run_all_reasons" => run_all_reasons, "notes" => notes,
            "changes" => changes.map { |c| c.to_h.transform_keys(&:to_s).compact }, "universe_size" => universe_size
          }
        end
      end

      attr_reader :map, :config, :git

      def initialize(map:, config: Config.new, git: Git.new)
        @map = map
        @config = config
        @git = git
      end

      # base: the branch the change goes into; the comparison starts at the
      # merge base. head: a commit, or nil for the working tree.
      # also: test files to add regardless (for example, the ones that failed
      # last time).
      def predict(base:, head: nil, also: [])
        base_rev = git.merge_base(base, head || "HEAD")
        changes = git.changes(base_rev, head)
        @changed = changes.flat_map(&:paths).to_set
        @selected = Hash.new { |h, k| h[k] = [] }
        @run_all = []
        @notes = []
        @universes = {}
        @recorded = map.metadata["commit"]
        @drift = drift_since_recording(base_rev)

        if changes.size > config["max_changed_files"]
          run_all!("#{changes.size} changed files, over max_changed_files (#{config['max_changed_files']})")
        else
          changes.each { |change| explain(change, base_rev, head) }
        end

        universe = test_universe(head)
        universe.select { |t| config.match?("always_run", t) }.each { |t| select!(t, "always_run") }
        select_tests_the_map_does_not_describe(universe, head)
        also.each { |t| select!(t, "requested") }

        known = ->(unit) { universe.include?(self.class.file_of(unit)) }
        tests = (@run_all.any? ? universe.to_a : collapse(@selected.keys.select(&known))).sort
        Prediction.new(
          mode: @run_all.any? ? "all" : "some", base: base_rev, head: head, tests: tests,
          reasons: @selected.select { |t, _| known.call(t) }.transform_values(&:uniq),
          run_all_reasons: @run_all.uniq, notes: @notes.uniq, changes: changes, universe_size: universe.size
        )
      end

      # A unit is a test file, or "file#Class" for one class of a file that the
      # recording split by class (see Minitest::Crystalball.test_file_resolver).
      def self.file_of(unit)
        unit.split("#", 2).first
      end

      # Shell commands that run a selection: whole files in one command, and
      # one filtered command per file selected by class (Minitest matches -n
      # against "Class#method").
      def self.commands(tests, runner: "bin/rails test")
        whole, classes = tests.partition { |t| !t.include?("#") }
        by_file = classes.group_by { |t| file_of(t) }.reject { |file, _| whole.include?(file) }
        commands = []
        commands << "#{runner} #{whole.join(' ')}" if whole.any?
        by_file.each do |file, units|
          names = units.map { |u| Regexp.escape(u.split("#", 2).last) }
          commands << "#{runner} #{file} -n '/^(#{names.join('|')})#/'"
        end
        commands
      end

      private

      # A whole file wins over its classes.
      def collapse(units)
        whole = units.reject { |u| u.include?("#") }.to_set
        units.reject { |u| u.include?("#") && whole.include?(self.class.file_of(u)) }
      end

      def explain(change, base_rev, head)
        paths = change.paths
        if paths.all? { |p| config.match?("ignore", p) } && !explicitly_mapped?(paths)
          return note("ignored: #{change.path}")
        end

        if (full = paths.find { |p| config.match?("full_suite_on", p) })
          return run_all!("full_suite_on: #{full}")
        end

        if paths.any? { |p| config.match?("test_globs", p) }
          select!(change.path, "changed test") unless change.deleted?
          return
        end

        return explain_data_file(change) if paths.any? { |p| config.match?("data_files", p) }

        if config["boot_files"] == "run_all" && (boot = paths.find { |p| map.boot_files.include?(p) })
          return run_all!("boot file: #{boot}") if boot_time_change?(change, boot, base_rev, head)

          note("boot file, no boot-time line changed: #{boot}")
        end

        if config["boot_files"] == "run_all" &&
           (loaded = paths.find { |p| config.match?("load_line_files", p) && map.load_lines.key?(p) }) &&
           changes_lines?(change, map.load_lines[loaded], base_rev, head)
          return run_all!("load-time line of #{loaded}: it ran while the test files loaded, outside any test")
        end

        before = change.added? ? nil : git.show(base_rev, change.old_path || change.path)
        after = change.deleted? ? nil : git.show(head, change.path)

        # Only an in-place edit can be formatting only: a rename changes the
        # path a loader resolves (and so the constant), whatever the content.
        if change.status == "M" && FormattingChecker.pure_formatting?(change.path, before, after)
          return note("formatting only: #{change.path}")
        end

        explained = false
        explained |= explain_locale(change, before, after)
        explained |= explain_fixture(change)
        explained |= explain_schema(change, before, after)
        explicit = explain_marks(change) | explain_proxies(change) | explain_inputs(change)
        explained |= explicit
        explained |= explain_from_map(change, base_rev, head, before, explicit: explicit)
        explained ||= explain_new_file(change, head)
        return if explained

        if paths.any? { |p| config.match?("unmapped_ok", p) }
          note("no test in this suite reaches #{change.path} (unmapped_ok)")
        elsif change.deleted?
          note("deleted, and no test reached it: #{change.path}")
        elsif config["unmapped"] == "siblings" && (siblings = sibling_tests(change.path, head)).any?
          siblings.each { |test| select!(test, "sibling of #{change.path}, which the map does not know") }
        elsif config["unmapped"] != "ignore"
          run_all!("not in the map: #{change.path}")
        else
          note("not in the map, ignored by configuration: #{change.path}")
        end
      end

      # The test files named after `path` by convention, that exist at `head`:
      # app/<dir>/<rest>.rb and lib/<rest>.rb answer test/<dir>/<rest>_test.rb
      # and test/lib/<rest>_test.rb. Anything else has no sibling.
      def sibling_tests(path, head)
        candidate =
          case path
          when %r{\Aapp/([^/]+)/(.+)\.rb\z} then "test/#{Regexp.last_match(1)}/#{Regexp.last_match(2)}_test.rb"
          when %r{\Alib/(.+)\.rb\z} then "test/lib/#{Regexp.last_match(1)}_test.rb"
          end
        candidate && test_universe(head).include?(candidate) ? [ candidate ] : []
      end

      # A change to a file executed during boot affects every test only when it
      # touches a line that ran at boot (a class body, a method definition).
      # Without line data, or for anything but an in-place edit, assume it does.
      def boot_time_change?(change, path, base_rev, head)
        changes_lines?(change, map.boot_lines[path], base_rev, head)
      end

      # Whether the change touches any of `lines` (old line numbers). An edit
      # git cannot place, a removal or a rename counts as touching them.
      def changes_lines?(change, lines, base_rev, head)
        return true if lines.nil? || lines.empty? || change.status != "M"
        return true unless (rev = line_base(change.path, base_rev))

        changed = git.changed_old_lines(rev, head, change.path)
        changed.empty? || changed.any? { |n| lines.include?(n) }
      end

      # What changed between the commit the map was recorded at and the base:
      # a Set of paths, or nil when the map does not say or git cannot tell.
      def drift_since_recording(base_rev)
        unless @recorded
          run_all!("the map does not name the commit it was recorded at; re-record it")
          return nil
        end
        return Set.new if git.rev_parse(@recorded) == base_rev

        git.changes(@recorded, base_rev).flat_map(&:paths).to_set
      rescue Git::Error
        run_all!("the map's commit #{@recorded[0, 12]} is not in this repository; fetch it or re-record")
        nil
      end

      # A test file the map has never seen, or one edited since the recording,
      # may exercise anything: the map cannot say what, so it runs. So does what
      # an input added or edited since then generates: a rules file that reached
      # main after the recording is a class the map never saw, in a runner file
      # it did see.
      def select_tests_the_map_does_not_describe(universe, head)
        recorded = map.tests.keys.map { |unit| self.class.file_of(unit) }.to_set
        universe.each do |test|
          if !recorded.include?(test)
            select!(test, "not in the map (added after the recording?)")
          elsif @drift&.include?(test)
            select!(test, "changed since the recording")
          end
        end
        inputs = @drift.to_a.select { |p| config.input_tests_for(p).any? }
        return if inputs.empty?

        present = git.files(head).to_set
        inputs.select { |p| present.include?(p) }.each do |path|
          config.input_tests_for(path).each { |t| select!(expand_input(t, path), "input changed since the recording: #{path}") }
        end
      end

      # The revision whose line numbers match the map's for `path`: the base,
      # or the recorded commit when the file changed in between (then the diff
      # also carries main's own edits since the recording, which selects more,
      # never fewer). nil when the recorded version cannot be read.
      def line_base(path, base_rev)
        return nil if @drift.nil?
        return base_rev unless @drift.include?(path)

        git.show(@recorded, path) ? @recorded : nil
      end

      def explicitly_mapped?(paths)
        paths.any? do |p|
          config.input_tests_for(p).any? || config.proxy_targets_for(p).any? || config.mark_names_for(p).any?
        end
      end

      def explain_locale(change, before, after)
        return false unless config.match?("locale_globs", change.path)

        keys = LocaleDiff.changed_keys(before, after)
        keys.each { |key| map.tests_with("keys", key).each { |t| select!(t, "translation #{key}") } }
        note("#{change.path}: #{keys.size} changed key(s)")
        true
      rescue Psych::Exception => e
        run_all!("locale file not parseable (#{change.path}): #{e.message.lines.first&.strip}")
        true
      end

      def explain_fixture(change)
        return false unless config.match?("fixture_globs", change.path)

        # No test queried a table of that name: the file may be read as a file
        # (test/fixtures/files/…), so its name explains nothing and the map or
        # the unmapped rule decides.
        table = fixture_table(change.path)
        tests = map.tests_with("tables", table)
        tests.each { |t| select!(t, "fixture table #{table}") }
        tests.any?
      end

      def explain_schema(change, before, after)
        return false unless change.path == config["schema_path"]

        tables = SchemaDiff.changed_tables(before, after)
        tables.each { |table| map.tests_with("tables", table).each { |t| select!(t, "schema table #{table}") } }
        note("#{change.path}: #{tables.size} changed table(s)")
        true
      end

      def explain_marks(change)
        names = change.paths.flat_map { |p| config.mark_names_for(p) }.uniq
        names.each { |name| map.tests_with("marks", name).each { |t| select!(t, "mark #{name}") } }
        names.any?
      end

      def explain_proxies(change)
        targets = change.paths.flat_map { |p| config.proxy_targets_for(p) }.uniq
        targets.each { |target| map.tests_touching(target).each { |t| select!(t, "proxy #{target}") } }
        targets.any?
      end

      def explain_inputs(change)
        tests = change.paths.flat_map { |p| config.input_tests_for(p).map { |t| expand_input(t, p) } }.uniq
        tests.each { |t| select!(t, "input #{change.path}") }
        tests.any?
      end

      # "{path_ident}" in an inputs target is the changed path with every
      # non-word character replaced by "_" (a generated class name). A class the
      # map never recorded falls back to its whole file.
      def expand_input(target, path)
        unit = target.gsub("{path_ident}", path.gsub(/\W/, "_"))
        return unit unless unit.include?("#")

        map.tests.key?(unit) ? unit : self.class.file_of(unit)
      end

      # explicit: a mark, proxy or input already names the dependents, so the
      # load-time rule (which exists because the map cannot name them) yields.
      def explain_from_map(change, base_rev, head, before, explicit: false)
        if (bodies = changed_method_bodies(change, base_rev, head, before))
          tests = map.tests_running(change.path, bodies)
          tests.each { |t| select!(t, "runs a changed method of #{change.path}") }
          note("#{change.path}: method-level, #{bodies.size} method(s)")
          return true
        end

        if !explicit && load_time_only?(change, before)
          run_all!("load-time file: #{change.path}")
          return true
        end

        found = false
        change.paths.each do |path|
          tests = map.tests_touching(path)
          found ||= !tests.empty?
          tests.each { |t| select!(t, "touches #{path}") }
        end
        found
      end

      # A data file's values reach the tests that ran the file that loaded it.
      # Not only the method holding the load: a cache around it (`@x ||=
      # begin ... end`, or a caller that memoizes) runs that line once per
      # process, so only the first test records it (seeded faults in an app's
      # config, 2026-11-06: 5 of 19 failing test files escaped the
      # method-level selection, none the file-level one). Every step that
      # cannot be shown from the recording runs everything.
      def explain_data_file(change)
        path = change.path
        status = map.metadata["data_loads"]
        unless status == "recorded"
          return run_all!("#{path} is a data file, and the recording could not see data loads (#{status || 'not watched'})")
        end

        loads = map.data_loads(path).transform_values do |sites|
          sites.reject { |site| config.match?("data_load_sites_ignored", site.sub(/:\d+\z/, "")) }
        end
        if (boot = loads["boot"].first)
          return run_all!("#{path} is loaded while the app boots (#{boot}): its values can live anywhere")
        end
        return run_all!("#{path} is a data file no recorded load reached") if loads["sites"].empty?

        loads["sites"].each do |site|
          file, line = site.split(/:(?=\d+\z)/)
          if config.match?("test_globs", file)
            select!(file, "loads #{path} itself (#{site})")
            next
          end

          body = MethodRanges.enclosing(MethodRanges.bodies(git.show(@recorded, file)), [line.to_i])&.first
          return run_all!("#{path} is loaded outside a method (#{site})") unless body

          map.tests_touching(file).each { |t| select!(t, "runs #{file}, which loads #{path} (#{site})") }
        end
        map.tests_touching(path).each { |t| select!(t, "reads #{path}") }
        note("#{path}: data file, loaded at #{loads['sites'].join(', ')}")
      end

      # A file added or removed since the recording is in no test's record, yet
      # it reaches a test in two ways the map can follow: the test lists its
      # directory (a recorded glob matches the path), or, for Ruby under an
      # autoload root, something names its constant. Whatever either finds is
      # selected; when neither finds anything, the unmapped rule decides.
      def explain_new_file(change, head)
        return false unless config["follow_new_files"] && (change.added? || change.deleted?)

        listed = map.tests_listing(change.path)
        listed.each { |t| select!(t, "lists the directory of #{change.path}") }
        named = change.added? && explain_constant(change, head)
        listed.any? || named
      end

      # The tests of every file that names the new constant. A file naming it
      # that no test touched, and that this change does not explain on its
      # own, is a way in the map cannot follow: everything runs.
      def explain_constant(change, head)
        return false unless (name = constant_for(change.path))

        word = name.split("::").last
        namers = git.grep_files(head, word, config["constant_reference_globs"])
                    .reject { |f| f == change.path || config.match?("ignore", f) || config.match?("unmapped_ok", f) }
        return false if namers.empty?

        lost = namers.find { |f| !config.match?("test_globs", f) && map.tests_touching(f).empty? && !@changed.include?(f) }
        if lost
          run_all!("#{lost} names #{word} (#{change.path}) and no test touched it")
          return true
        end

        namers.each do |f|
          select!(f, "names #{word} (#{change.path})") if config.match?("test_globs", f)
          map.tests_touching(f).each { |t| select!(t, "touches #{f}, which names #{word} (#{change.path})") }
        end
        note("#{change.path}: #{name}, named in #{namers.size} file(s)")
        true
      end

      # app/models/fence/tail.rb -> "Fence::Tail" under the root app/models
      # (the longest autoload root the path is in); nil outside them or for a
      # file that is not Ruby. Acronym inflections are not known here: a name
      # spelled otherwise is found nowhere, and the unmapped rule decides.
      def constant_for(path)
        return nil unless path.end_with?(".rb")

        parts = path.delete_suffix(".rb").split("/")
        cut = (1...parts.size).reverse_each.find do |i|
          config["autoload_roots"].any? { |root| Config.glob_match?(root, parts.first(i).join("/")) }
        end
        return nil unless cut

        parts.drop(cut).map { |part| part.split("_").map(&:capitalize).join }.join("::")
      end

      # A Ruby file whose recorded lines never include a method body ran only
      # while it was loaded (routes, configuration, class macros), once per
      # process, inside whichever test loaded it first. The tests that depend on
      # what it set up never run its lines again, so the map cannot name them.
      def load_time_only?(change, before)
        return false unless change.path.end_with?(".rb") && map.lines?(change.path)

        touching = map.tests_touching(change.path)
        return false if touching.empty?

        source = if @drift&.include?(change.path) then git.show(@recorded, change.path)
                 else before || git.show(nil, change.path)
                 end
        return true if source.nil? && @drift&.include?(change.path)

        bodies = MethodRanges.bodies(source)
        return false if bodies.nil?
        return true if bodies.empty?

        map.tests_running(change.path, bodies).empty?
      end

      # The method bodies (line ranges in the old version) a Ruby edit touches,
      # when every changed line is inside one; nil means file-level selection.
      def changed_method_bodies(change, base_rev, head, before)
        return nil unless change.status == "M" && change.path.end_with?(".rb") && map.lines?(change.path)
        return nil if map.tests_touching(change.path).empty?

        return nil unless (rev = line_base(change.path, base_rev))

        lines = git.changed_old_lines(rev, head, change.path)
        MethodRanges.enclosing(MethodRanges.bodies(rev == base_rev ? before : git.show(rev, change.path)), lines.to_a)
      end

      # test/fixtures/admin/users.yml -> admin_users
      def fixture_table(path)
        rel = path.split("fixtures/", 2).last
        File.join(File.dirname(rel), File.basename(rel, ".*")).delete_prefix("./").tr("/", "_")
      end

      # Asked once per head: the siblings rule asks it for every change.
      def test_universe(head)
        (@universes ||= {})[head] ||= Set.new(git.files(head).select { |f| config.match?("test_globs", f) })
      end

      def select!(test, reason)
        @selected[test] << reason
      end

      def run_all!(reason)
        @run_all << reason
      end

      def note(message)
        @notes << message
        nil
      end
    end
  end
end
