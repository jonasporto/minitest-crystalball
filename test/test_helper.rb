# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require "json"
require "minitest/crystalball/predictor"

# A throwaway git repository for predictor tests.
class GitRepo
  attr_reader :dir

  def initialize
    @dir = Dir.mktmpdir("crystalball-repo")
    git("init", "-q", "-b", "main")
    git("config", "user.email", "test@example.com")
    git("config", "user.name", "Test")
    git("config", "commit.gpgsign", "false")
  end

  def write(path, content)
    full = File.join(dir, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, content)
  end

  def remove(path)
    git("rm", "-q", path)
  end

  def commit(message = "change")
    git("add", "-A")
    git("commit", "-q", "-m", message)
    git("rev-parse", "HEAD").strip
  end

  def branch(name)
    git("checkout", "-q", "-b", name)
  end

  def git(*args)
    out, err, status = Open3.capture3("git", *args, chdir: dir)
    raise "git #{args.join(' ')}: #{err}" unless status.success?

    out
  end

  def cleanup
    FileUtils.rm_rf(dir)
  end
end

module PredictorHelpers
  # A map from a compact description: { "test/a_test.rb" => { "files" => [...] } }
  def build_map(tests, boot_files: [], boot_lines: {})
    full = tests.transform_values do |entry|
      Minitest::Crystalball::Map::KINDS.to_h { |k| [k, entry.fetch(k, [])] }.merge("count" => 1)
    end
    Minitest::Crystalball::Map.new(tests: full, boot_files: boot_files | boot_lines.keys, boot_lines: boot_lines)
  end

  def predict(repo, map, config = {}, head: nil)
    Minitest::Crystalball::Predictor.new(
      map: map,
      config: Minitest::Crystalball::Config.new(config),
      git: Minitest::Crystalball::Git.new(repo.dir)
    ).predict(base: "main", head: head)
  end
end
