# frozen_string_literal: true

require "digest"
require "fileutils"
require "pathname"

abort "Usage: ruby build.rb PRISTINE_ROUGE_GEM_DIR EMPTY_OUTPUT_DIR" if ARGV.size != 2
abort "Use CRuby 4.x" if RUBY_ENGINE != "ruby" || !RUBY_VERSION.start_with?("4.")
source, output = ARGV.map { |path| File.expand_path(path) }
lib = File.join(source, "lib")
entry = File.join(lib, "rouge.rb")
digest = Digest::SHA256.new
Dir.glob("lib/**/*.rb", base: source).sort.each do |relative|
  digest << relative << "\0" << File.binread(File.join(source, relative))
end
if digest.hexdigest != "8b977c937f9a65adef241b5d6ebba9870a563e4d806a306f092f0bf37d92727d"
  abort "Expected the pristine Ruby source tree from Rouge 5.1.0"
end
FileUtils.mkdir_p(output)
abort "Use an empty output directory" unless Dir.empty?(output)
$LOAD_PATH.unshift(lib)
require entry
abort "Expected Rouge 5.1.0" if Rouge.version != "5.1.0"

original = File.read(entry)
eager = <<~'RUBY'
  Dir.glob('rouge/lexers/*.rb', base: __dir__).each do |file|
    require_relative file
  end
RUBY
raise "Expected one catalogue load" if original.scan(eager).size != 1
replacement = <<~'RUBY'
  require_relative 'rouge/lexers/plain_text'
  require_relative 'rouge/lexers/ruby'
  require_relative 'rouge/pruner_catalog'
RUBY
target = File.join(output, "lib", "rouge")
FileUtils.mkdir_p(target)
File.write(File.join(output, "lib", "rouge.rb"), original.sub(eager, replacement))
order = Rouge::Lexer.instance_eval { registry.keys }
lexer_root = Pathname.new(File.join(lib, "rouge"))
constants = Rouge::Lexers.constants(false).sort.to_h do |name|
  path, = Rouge::Lexers.const_source_location(name, false)
  relative = Pathname.new(path).relative_path_from(lexer_root).to_s
  raise "Unexpected lexer source" unless relative.start_with?("lexers/")
  [name, relative]
end
File.write(File.join(target, "pruner_index.rb"), <<~RUBY)
  # frozen_string_literal: true
  module Rouge
    module PrunerCatalog
      TAG_ORDER = #{order.inspect}.freeze
      LEXER_FILES = #{constants.inspect}.freeze
      BUILTIN_NAMES = #{Rouge::Lexer.all.map(&:name).inspect}.to_set.freeze
    end
  end
RUBY
FileUtils.cp(File.join(__dir__, "pruner_catalog.rb"), target)
FileUtils.cp(File.join(__dir__, "pruner_all_lexers.rb"), target)
