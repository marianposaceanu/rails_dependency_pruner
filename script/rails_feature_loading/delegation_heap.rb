# frozen_string_literal: true

require_relative "../heap_dump"

FRAMEWORK_GEMS = %w[
  actioncable actionmailbox actionmailer actionpack actiontext actionview
  activejob activemodel activerecord activestorage activesupport railties
].to_set.freeze

def framework(source)
  gem = source[%r{/gems/([^/]+)-\d[^/]*/}, 1]
  FRAMEWORK_GEMS.include?(gem) ? gem : "other"
end

def summarize(path)
  objects = 0
  shallow_bytes = 0
  iseq_bytes = 0
  instruction_sequences = Set.new
  HeapDump.each_object(path) do |row|
    next unless row["line"] == 146
    next unless row["file"]&.end_with?("/active_support/delegation.rb")

    objects += 1
    shallow_bytes += row.fetch("memsize")
    if row["imemo_type"] == "iseq"
      instruction_sequences.add(row.fetch("address"))
      iseq_bytes += row.fetch("memsize")
    end
  end

  declarations = Hash.new { |hash, address| hash[address] = Set.new }
  HeapDump.each_object(path) do |row|
    next unless row["imemo_type"] == "ment"
    row.fetch("references", []).each do |address|
      next unless instruction_sequences.include?(address)
      declarations[address].add(framework(row.fetch("file", "")))
    end
  end
  frameworks = declarations.values.map { |owners| owners.one? ? owners.first : "multiple" }

  {
    traced_objects: objects,
    shallow_bytes: shallow_bytes,
    iseqs: instruction_sequences.size,
    iseq_bytes: iseq_bytes,
    iseqs_with_method_entries: declarations.size,
    by_declaration_framework: HeapDump.ranked_counts(frameworks.tally)
  }
end

parser = HeapDump.parser("Count retained CRuby objects allocated by Active Support 8.1.4.1's delegate generator.")
HeapDump.report(parser) { |path| summarize(path) }
