# frozen_string_literal: true

require "yaml"

class Catalog
  def self.labels
    @labels ||= YAML.load_file(File.expand_path("../config/labels.yml", __dir__))
  end
end
