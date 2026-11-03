# frozen_string_literal: true

class Widget
  def label
    File.read(File.expand_path("../config/labels.yml", __dir__)).lines.first.strip
  end
end
