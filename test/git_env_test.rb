# frozen_string_literal: true

require_relative "test_helper"

# A git hook exports GIT_DIR and GIT_INDEX_FILE. Run from one (bin/check in a
# worktree's pre-commit), every git command the gem or its tests aim at
# another directory went to the hook's repository instead: it was
# re-initialised as bare, given a test identity, and committed into.
class GitEnvTest < Minitest::Test
  def test_a_hooks_git_dir_does_not_reach_the_repositories_the_gem_names
    outer = GitRepo.new
    outer.write("outer.txt", "1\n")
    before = outer.commit("outer")

    with_env("GIT_DIR" => File.join(outer.dir, ".git"), "GIT_INDEX_FILE" => File.join(outer.dir, ".git", "index")) do
      inner = GitRepo.new
      inner.write("inner.txt", "2\n")
      head = inner.commit("inner")

      assert_equal head, Minitest::Crystalball::Git.new(inner.dir).send(:run, "rev-parse", "HEAD").strip
      inner.cleanup
    end

    assert_equal before, outer.git("rev-parse", "HEAD").strip
    assert_equal "false", outer.git("config", "core.bare").strip
    assert_equal ["main"], outer.git("branch", "--format=%(refname:short)").lines.map(&:strip)
  ensure
    outer&.cleanup
  end

  private

  def with_env(values)
    saved = values.keys.to_h { |k| [k, ENV[k]] }
    values.each { |k, v| ENV[k] = v }
    yield
  ensure
    saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end
end
