# frozen_string_literal: true

require "open3"
require "set"

module Minitest
  module Crystalball
    # The few git questions the predictor asks, through the git command line.
    class Git
      Change = Struct.new(:status, :path, :old_path, keyword_init: true) do
        def added? = status == "A"
        def deleted? = status == "D"
        def renamed? = status == "R"
        def paths = [path, old_path].compact.uniq
      end

      class Error < StandardError; end

      # What a git hook exports to the commands it runs. Each command here
      # names its repository by `dir`; inherited, these would point it at the
      # hook's repository instead (2026-11-05: the suite, run from a
      # worktree's pre-commit hook, re-initialised and committed into the
      # real repository).
      HOOK_ENV = %w[GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY
                    GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX].to_h { |name| [name, nil] }.freeze

      attr_reader :dir

      def initialize(dir = Dir.pwd)
        @dir = dir
      end

      def merge_base(a, b = "HEAD")
        run("merge-base", a, b).strip
      end

      def rev_parse(rev)
        run("rev-parse", rev).strip
      end

      # Changes from `base` to `head`. Without `head`, to the working tree,
      # including staged, unstaged and untracked files.
      def changes(base, head = nil)
        args = ["diff", "--name-status", "-M", "--no-color", base]
        args << head if head
        changes = run(*args).lines.filter_map { |line| parse_status(line) }
        if head.nil?
          run("ls-files", "--others", "--exclude-standard").lines.each do |line|
            path = line.strip
            changes << Change.new(status: "A", path: path) unless path.empty?
          end
        end
        changes.uniq { |c| [c.status, c.path, c.old_path] }
      end

      # Lines of the old version of a file that a change touches, by number:
      # every removed or modified line, and for a pure insertion the lines on
      # both sides of it. nil when git cannot tell (binary file).
      def changed_old_lines(base, head, path, old_path = nil)
        args = ["diff", "-U0", "--no-color", "-M", base]
        args << head if head
        args += ["--", *[old_path, path].compact.uniq]
        lines = Set.new
        run(*args).each_line do |line|
          next unless (m = line.match(/^@@ -(\d+)(?:,(\d+))? \+\d+(?:,\d+)? @@/))

          start = m[1].to_i
          count = m[2] ? m[2].to_i : 1
          if count.zero?
            lines << start << start + 1
          else
            (start...(start + count)).each { |n| lines << n }
          end
        end
        lines
      end

      # The last `count` merge commits on the first-parent line of `ref`.
      def merge_commits(ref = "HEAD", count = 100)
        run("log", "--merges", "--first-parent", "-n", count.to_s, "--format=%H", ref).lines.map(&:strip)
      end

      # Paths in `rev`, or in the working tree (tracked and untracked, not
      # ignored) when `rev` is nil.
      def files(rev = nil)
        if rev
          run("ls-tree", "-r", "--name-only", rev).lines.map(&:strip)
        else
          run("ls-files", "--cached", "--others", "--exclude-standard").lines.map(&:strip)
            .select { |f| File.file?(File.join(dir, f)) }
        end
      end

      # File contents at `rev`, or in the working tree when `rev` is nil.
      # nil when the file does not exist there.
      def show(rev, path)
        if rev.nil?
          full = File.join(dir, path)
          return File.file?(full) ? File.read(full) : nil
        end

        out, _err, status = Open3.capture3(HOOK_ENV, "git", "show", "#{rev}:#{path}", chdir: dir)
        status.success? ? out : nil
      end

      # Files at `rev` (the working tree when nil, untracked included) that
      # contain `word` as a whole word, among `pathspecs`.
      def grep_files(rev, word, pathspecs)
        args = ["grep", "-l", "-w", "-F", "-e", word]
        args << (rev || "--untracked")
        args += ["--", *pathspecs]
        out, err, status = Open3.capture3(HOOK_ENV, "git", *args, chdir: dir)
        return [] if status.exitstatus == 1
        raise Error, "git #{args.join(' ')}: #{err.strip}" unless status.success?

        out.lines.map { |line| line.strip.delete_prefix("#{rev}:") }
      end

      private

      def parse_status(line)
        fields = line.chomp.split("\t")
        return nil if fields.size < 2

        code = fields[0][0]
        case code
        when "R", "C" then Change.new(status: code == "R" ? "R" : "A", path: fields[2], old_path: fields[1])
        else Change.new(status: code, path: fields[1])
        end
      end

      def run(*args)
        out, err, status = Open3.capture3(HOOK_ENV, "git", *args, chdir: dir)
        raise Error, "git #{args.join(' ')}: #{err.strip}" unless status.success?

        out
      end
    end
  end
end
