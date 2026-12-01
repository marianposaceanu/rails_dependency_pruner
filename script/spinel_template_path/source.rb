# frozen_string_literal: true

require "digest"
require "prism"

module SpinelTemplatePathSource
  BODY_SHA256 = "265d82861d861493c27b8a7952d5ebc792fa755f5855401083bdab8904267ed1"

  def self.read(path)
    tree = Prism.parse_file(path).value
    method = tree.breadth_first_search do |node|
      node.is_a?(Prism::DefNode) && node.name == :virtual
    end
    raise "Expected ActionView::TemplatePath.virtual" unless method

    body = method.location.slice
    if Digest::SHA256.hexdigest(body) != BODY_SHA256
      raise "The Rails method differs from the studied revisions"
    end
    body
  end
end
