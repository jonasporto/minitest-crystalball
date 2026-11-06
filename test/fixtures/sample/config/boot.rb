# frozen_string_literal: true

# Runs while the sample boots, before any test.
BOOTED_AT = :boot

# A data file loaded while booting: its values can end up anywhere.
require "yaml"
FLAGS = YAML.load_file(File.expand_path("flags.yml", __dir__))
