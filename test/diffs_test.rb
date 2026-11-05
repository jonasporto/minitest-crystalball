# frozen_string_literal: true

require_relative "test_helper"
require "minitest/crystalball/strategies/notifications"

class LocaleDiffTest < Minitest::Test
  def test_changed_added_and_removed_keys_without_the_locale
    before = "en:\n  a:\n    b: One\n    c: Two\n"
    after = "en:\n  a:\n    b: Uno\n    d: Three\n"

    assert_equal %w[a.b a.c a.d].sort, Minitest::Crystalball::LocaleDiff.changed_keys(before, after).sort
  end

  def test_a_new_file_counts_every_key
    assert_equal ["x.y"], Minitest::Crystalball::LocaleDiff.changed_keys(nil, "pt:\n  x:\n    y: Z\n")
  end
end

class SchemaDiffTest < Minitest::Test
  def test_tables_with_a_changed_column_or_foreign_key
    before = <<~RUBY
      create_table "a" do |t|
        t.string "x"
      end
      create_table "b" do |t|
        t.string "y"
      end
    RUBY
    after = before.sub('t.string "x"', 't.text "x"') + %(add_foreign_key "b", "a"\n)

    assert_equal %w[a b], Minitest::Crystalball::SchemaDiff.changed_tables(before, after).sort
  end
end

class FormattingCheckerTest < Minitest::Test
  Checker = Minitest::Crystalball::FormattingChecker

  def test_whitespace_and_comments_only
    assert Checker.pure_formatting?("a.rb", "def a\n  1\nend\n", "# note\ndef a\n\n    1\nend\n")
  end

  def test_a_code_change_is_not_formatting
    refute Checker.pure_formatting?("a.rb", "def a\n  1\nend\n", "def a\n  2\nend\n")
  end

  def test_other_file_types_are_never_formatting_only
    refute Checker.pure_formatting?("a.yml", "a: 1\n", "a: 1\n\n")
  end

  # Both seen in an app's code: a space inside a string is part of the value,
  # and a line that starts with an interpolation is code, not a comment.
  def test_a_space_inside_a_string_is_not_formatting
    refute Checker.pure_formatting?("a.rb", "x = \"card card--own\"\n", "x = \"cardcard--own\"\n")
  end

  def test_a_line_starting_with_an_interpolation_is_code
    before = "sql = <<~SQL\n  WHERE a\n  \#{'AND NOT b' if c}\nSQL\n"
    after = "sql = <<~SQL\n  WHERE a\n  \#{'AND b' if c}\nSQL\n"
    refute Checker.pure_formatting?("a.rb", before, after)
  end

  def test_ruby_that_does_not_parse_is_never_formatting_only
    refute Checker.pure_formatting?("a.rb", "def a\n  1\nend\n", "def a\n  1\n")
  end

  def test_erb_comments_and_indentation_only
    assert Checker.pure_formatting?("a.html.erb", "<p>\n<%= a %>\n</p>\n", "<%# note %>\n<p>\n    <%= a %>\n</p>\n")
  end

  def test_erb_space_inside_a_line_is_not_formatting
    refute Checker.pure_formatting?("a.html.erb", "<p class=\"a b\"></p>\n", "<p class=\"ab\"></p>\n")
  end

  def test_an_erb_line_starting_with_a_hash_is_markup
    refute Checker.pure_formatting?("a.html.erb", "<p>\n# one\n</p>\n", "<p>\n# two\n</p>\n")
  end
end

class NotificationsTablesTest < Minitest::Test
  def test_tables_in_sql
    sql = 'SELECT "widgets".* FROM "widgets" INNER JOIN "public"."gadgets" ON 1=1 WHERE x IN (SELECT 1 FROM parts)'

    assert_equal %w[widgets gadgets parts], Minitest::Crystalball::Strategies::Notifications.tables_in(sql)
  end
end
