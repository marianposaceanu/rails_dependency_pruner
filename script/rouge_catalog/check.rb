# frozen_string_literal: true

require "digest"
require "json"
require "rouge"
require "timeout"

abort "Use CRuby 4.x and Rouge 5.1.0" if RUBY_ENGINE != "ruby" || !RUBY_VERSION.start_with?("4.") || Rouge.version != "5.1.0"
mode = ARGV.fetch(0)
checks = []
loaded_at_boot = $LOADED_FEATURES.count { |path| path.include?("/rouge/lexers/") }
sample = "puts :example\n"
case mode
when "warm"
  %w[ruby rb plaintext].each { |tag| checks << Rouge.highlight(sample, tag, "html") }
when "lookup"
  checks << Rouge::Lexer.find("unregistered-example")
  checks << Rouge::Lexer.find("python").name
  checks << Rouge::Lexer.find_fancy("ruby?debug=false", sample).class.name
  checks << Rouge::Lexer.guess(filename: "example.rb", source: sample).name
  checks << Rouge.highlight("<script>var n = 1;</script>", "html", "html")
when "constants"
  checks << Rouge::Lexers.constants(false).map(&:to_s).sort
  checks << Rouge::Lexers::TSX.lex("const n = 1").map { |token, chunk| [token.qualname, chunk] }
  checks << Rouge::Lexers::Python.name
when "registration"
  class ExampleLexer < Rouge::Lexers::PlainText
    tag "pruner-example"
    aliases "pruner-alias"
  end
  checks << Rouge::Lexer.find("pruner-alias").name
  checks << Rouge::Lexer.all.map(&:name)
when "threads"
  gate = Queue.new
  operations = [
    -> { Rouge::Lexer.find("ruby").name }, -> { Rouge::Lexer.find("python").name },
    -> { Rouge::Lexer.all.map(&:tag) }, -> { Rouge::Lexers::TSX.name }
  ]
  threads = (operations * 4).map do |operation|
    Thread.new do
      gate.pop
      operation.call
    end
  end
  threads.size.times { gate << true }
  checks.concat(Timeout.timeout(20) { threads.map(&:value) })
when "all"
  Rouge::Lexer.all.each do |lexer|
    names = [lexer.tag, *lexer.aliases].map { |tag| [tag, Rouge::Lexer.find(tag).name] }
    tokens = lexer.lex(lexer.demo).map { |token, chunk| [token.qualname, chunk] }
    checks << [lexer.name, names, lexer.filenames, lexer.mimetypes, Digest::SHA256.hexdigest(JSON.generate(tokens))]
  end
else
  abort "Expected warm, lookup, constants, registration, threads or all"
end
puts JSON.generate(
  checks: checks.size,
  digest: Digest::SHA256.hexdigest(JSON.generate(checks)),
  lexer_files_at_boot: loaded_at_boot,
  lexer_files_after: $LOADED_FEATURES.count { |path| path.include?("/rouge/lexers/") }
)
