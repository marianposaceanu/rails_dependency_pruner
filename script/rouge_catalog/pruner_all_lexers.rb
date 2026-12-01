# frozen_string_literal: true

Rouge::PrunerCatalog.load_all do
  Dir.glob("lexers/*.rb", base: __dir__).each do |file|
    require_relative file
  end
end
