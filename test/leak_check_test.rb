# frozen_string_literal: true

require_relative "test_helper"

# bin/leak-check is the gate that keeps private details out of this
# repository. The planted strings are built at runtime so this file itself
# stays clean.
class LeakCheckTest < Minitest::Test
  SCRIPT = File.expand_path("../bin/leak-check", __dir__)

  def setup
    @repo = GitRepo.new
    @repo.write("lib/ok.rb", "# Plain English, nothing private.\n")
  end

  def teardown
    @repo.cleanup
  end

  def run_check(env = {})
    Open3.capture2e(Minitest::Crystalball::Git::HOOK_ENV.merge(env), RbConfig.ruby, SCRIPT, @repo.dir)
  end

  def test_a_clean_repository_passes
    _out, status = run_check

    assert status.success?
  end

  def test_a_personal_home_path_fails
    @repo.write("notes.txt", "see /#{'Users'}/someone/project\n")
    out, status = run_check

    refute status.success?
    assert_includes out, "notes.txt:1: personal home path"
  end

  def test_a_real_email_fails_and_an_example_one_passes
    @repo.write("a.txt", "contact: someone@#{'company'}.io\n")
    @repo.write("b.txt", "contact: someone@example.com\n")
    out, status = run_check

    refute status.success?
    assert_includes out, "a.txt:1: email address"
    refute_includes out, "b.txt"
  end

  def test_non_english_text_fails
    @repo.write("c.md", "configura#{[0xE7, 0xE3].pack("U*")}o\n")
    out, status = run_check

    refute status.success?
    assert_includes out, "c.md:1: non-English text"
  end

  def test_private_terms_come_from_a_file_outside_the_repository
    terms = File.join(Dir.mktmpdir, "terms")
    File.write(terms, "acmecorp\n")
    @repo.write("lib/client.rb", "# built for AcmeCorp\n")
    out, status = run_check("LEAK_TERMS_FILE" => terms)

    refute status.success?
    assert_includes out, "lib/client.rb:1: private term"
  end
end
