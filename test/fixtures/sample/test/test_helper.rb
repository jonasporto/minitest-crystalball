# frozen_string_literal: true

# A tiny project the recorder runs against. Coverage starts before the code
# under test is loaded; the classes autoload, as in a Rails app without eager
# loading, so boot executes none of their lines.
require "minitest/crystalball"
Minitest::Crystalball.start_coverage!
Minitest::Crystalball.watch_data_loads!

ROOT = File.expand_path("..", __dir__)
$LOAD_PATH.unshift File.join(ROOT, "lib")
autoload :Widget, "widget"
autoload :Gadget, "gadget"
autoload :Catalog, "catalog"
require File.join(ROOT, "config", "boot")

Minitest::Crystalball.boot_snapshot!
require "minitest/autorun"
