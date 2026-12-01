# frozen_string_literal: true

abort "Use Ruby 4.x" unless RUBY_VERSION.start_with?("4.")

require "json"
require "optparse"

module HeapDump
  def self.each_object(path)
    File.foreach(path) { |line| yield JSON.parse(line) }
  end

  def self.ranked_counts(counts)
    counts.sort_by.with_index { |(_name, count), index| [-count, index] }.to_h
  end

  def self.parser(description)
    OptionParser.new do |options|
      options.banner = "Usage: #{File.basename($PROGRAM_NAME)} [options] HEAP..."
      options.separator description
      options.on("-h", "--help", "Show this help") do
        puts options
        exit
      end
    end
  end

  def self.report(parser)
    parser.permute!
    raise OptionParser::MissingArgument, "HEAP" if ARGV.empty?

    puts JSON.pretty_generate(ARGV.map { |path| yield path })
  rescue OptionParser::ParseError => error
    warn error.message, parser
    exit 2
  end
end
