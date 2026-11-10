# frozen_string_literal: true

require "yaml"

module Minitest
  module Crystalball
    # Prediction settings, read from .crystalball.yml. Every list holds globs
    # relative to the project root ("**" crosses directories).
    class Config
      DEFAULTS = {
        # Test files the selection is made of.
        "test_globs" => ["test/**/*_test.rb"],
        # A change here runs the whole suite.
        "full_suite_on" => ["Gemfile.lock", "test/test_helper.rb", ".crystalball.yml"],
        # Always selected (repository-wide checks, smoke tests).
        "always_run" => [],
        # Never a reason to run anything (documentation). Root-level only by
        # default: Markdown deeper in the tree can be test input. An explicit
        # inputs, proxies or marks entry wins over ignore.
        "ignore" => ["*.md", "docs/**"],
        # May legitimately reach no test of this suite (another suite owns
        # them); skipped only when the map has nothing for them.
        "unmapped_ok" => [],
        # Translation files: compared key by key.
        "locale_globs" => ["config/locales/**/*.yml"],
        # Fixture files: mapped through the table of the same name.
        "fixture_globs" => ["test/fixtures/**/*.yml"],
        # Compared table by table when it is not in full_suite_on.
        "schema_path" => "db/schema.rb",
        # mark name => globs; a change matching the globs selects the tests
        # carrying the mark (Minitest::Crystalball.mark).
        "marks" => {},
        # glob => test files. For data-driven tests that read their inputs while
        # being defined (outside any test, so nothing records the read): a
        # change matching the glob selects those test files.
        "inputs" => {},
        # glob => project files; a change matching the glob selects the tests
        # that touched any of those files. For sources run in a subprocess
        # (coverage cannot see them): point them at the Ruby file that spawns
        # the subprocess.
        "proxies" => {},
        # Data files read once and kept in memory (YAML, JSON configuration).
        # A change selects the tests that ran the file whose line loaded it
        # (recorded with Minitest::Crystalball.watch_data_loads!), plus the
        # tests that load it themselves. A file loaded while booting,
        # outside a method, or by nothing the recording saw runs everything.
        # full_suite_on wins over this list.
        "data_files" => [],
        # Files whose reads of a data file are not a use of its values (a
        # digest of every file's bytes for a cache key): their loads count
        # neither at boot nor in a test.
        "data_load_sites_ignored" => [],
        # Follow a file added or removed after the recording instead of running
        # everything: the tests whose recorded directory listings (globs) match
        # it, and for Ruby under autoload_roots, the tests of the files naming
        # its constant. Off: such a file is left to the unmapped rule.
        "follow_new_files" => false,
        # Directories whose Ruby files define a constant named by their path
        # (Zeitwerk: under "app/*", app/models/fence/tail.rb is Fence::Tail). A
        # Ruby file added there after the recording selects the tests of every
        # file that names its constant; nothing naming it, or a file naming it
        # that the map does not know, leaves the unmapped rule to decide.
        # Empty: added Ruby files are left to that rule.
        "autoload_roots" => [],
        # Where a constant can be named (git pathspecs).
        "constant_reference_globs" => ["*.rb", "*.erb", "*.rake", "*.builder", "*.jbuilder"],
        # Files whose load-time lines (what ran while the test files loaded,
        # outside any test: a helper's module body, a constant, a `setup do`)
        # run everything when changed; changes inside their methods select the
        # tests that ran them. For test support code taken out of
        # full_suite_on. Application files keep the map's own rules: their
        # class bodies load while the test files load too, and treating those
        # as load-time made every new method run everything.
        "load_line_files" => [],
        # What to do with a change to a file executed during boot, and with a
        # change the map cannot place: "run_all" (safe) or "ignore". For the
        # latter also "siblings": the test file named after it by convention
        # (app/models/widget.rb -> test/models/widget_test.rb, lib/x.rb ->
        # test/lib/x_test.rb) when one exists, everything when none does. A
        # file the recording never saw is most often one the branch added, and
        # its own test is what reaches it.
        "boot_files" => "run_all",
        "unmapped" => "run_all",
        # More changed files than this runs the whole suite.
        "max_changed_files" => 300
      }.freeze

      def self.load(path = ".crystalball.yml")
        data = File.exist?(path) ? (YAML.safe_load(File.read(path)) || {}) : {}
        unknown = data.keys - DEFAULTS.keys
        raise ArgumentError, "unknown setting(s) in #{path}: #{unknown.join(', ')}" if unknown.any?

        new(DEFAULTS.merge(data))
      end

      def initialize(values = DEFAULTS)
        @values = DEFAULTS.merge(values)
        { "boot_files" => %w[run_all ignore], "unmapped" => %w[run_all ignore siblings] }.each do |key, allowed|
          unless allowed.include?(@values[key])
            raise ArgumentError, "#{key} must be #{allowed.join(' or ')}, got #{@values[key].inspect}"
          end
        end
      end

      def to_h
        @values.dup
      end

      def [](key)
        @values.fetch(key)
      end

      def match?(key, path)
        Array(self[key]).any? { |glob| self.class.glob_match?(glob, path) }
      end

      def input_tests_for(path)
        self["inputs"].select { |glob, _tests| self.class.glob_match?(glob, path) }.values.flatten.uniq
      end

      def proxy_targets_for(path)
        self["proxies"].select { |glob, _targets| self.class.glob_match?(glob, path) }.values.flatten.uniq
      end

      def mark_names_for(path)
        self["marks"].select { |_name, globs| Array(globs).any? { |g| self.class.glob_match?(g, path) } }.keys
      end

      FLAGS = File::FNM_PATHNAME | File::FNM_EXTGLOB | File::FNM_DOTMATCH

      # "dir/**" means everything below dir, at any depth. File.fnmatch? reads a
      # trailing "**" as "*" (one level only), so it is tried as "dir/**/*" too.
      def self.glob_match?(glob, path)
        return true if File.fnmatch?(glob, path, FLAGS)

        glob.end_with?("/**") && File.fnmatch?("#{glob}/*", path, FLAGS)
      end
    end
  end
end
