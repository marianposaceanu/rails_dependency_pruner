# frozen_string_literal: true

require "active_record"
require "digest"
require "json"
require "stringio"
require "timeout"

abort "Use CRuby 4.x" if RUBY_ENGINE != "ruby" || !RUBY_VERSION.start_with?("4.")
abort "Use Active Record 8.1.4.1" if ActiveRecord.version.to_s != "8.1.4.1"

ADAPTER_FILES = %w[
  abstract/schema_creation abstract/schema_definitions abstract/schema_dumper
  sqlite3/schema_creation sqlite3/schema_definitions sqlite3/schema_dumper sqlite3/explain_pretty_printer
].freeze

def loaded_helpers
  ADAPTER_FILES.select do |file|
    $LOADED_FEATURES.any? { |path| path.end_with?("/active_record/connection_adapters/#{file}.rb") }
  end
end

class Reading < ActiveRecord::Base
end

def basic_queries(connection)
  Reading.create!(value: 20)
  Reading.where(value: 20).update_all(value: 21)
  observed = [Reading.sum(:value), Reading.where(value: 21).delete_all, Reading.count]
  raise "CRUD changed" if observed != [21, 1, 0]
  connection.select_value("SELECT 42")
end

mode = ARGV.fetch(0)
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
checks = []
before = nil
ActiveRecord::Base.with_connection do |connection|
  # Set up an existing schema without warming the Rails migration helpers.
  connection.execute("CREATE TABLE readings (id INTEGER PRIMARY KEY, value INTEGER NOT NULL)")
  checks << basic_queries(connection)
  before = loaded_helpers
  case mode
  when "query"
    checks << Reading.columns.map { |column| [column.name, column.type] }
  when "ddl"
    connection.create_table(:sensors) do |table|
      table.string :serial, null: false, index: { unique: true }
      table.references :reading, foreign_key: true
    end
    connection.add_column(:sensors, :label, :string)
    connection.rename_column(:sensors, :label, :display)
    checks << connection.columns(:sensors).map(&:name)
    checks << connection.indexes(:sensors).map { |index| [index.columns, index.unique] }.sort
    checks << connection.foreign_keys(:sensors).map(&:to_table)
    connection.drop_table(:sensors)
    checks << connection.table_exists?(:sensors)
  when "dump"
    schema = ActiveRecord::SchemaDumper.dump(ActiveRecord::Base.connection_pool, StringIO.new).string
    raise "Missing table in schema dump" unless schema.include?('create_table "readings"')
    checks << schema
  when "explain"
    plan = connection.explain(Reading.where(value: 1).arel)
    raise "Missing query plan" unless plan.include?("readings")
    checks << plan
  when "explicit"
    ADAPTER_FILES.each { |file| require "active_record/connection_adapters/#{file}" }
    checks << ADAPTER_FILES.map { |file| require("active_record/connection_adapters/#{file}") }
    checks << ActiveRecord::ConnectionAdapters::SQLite3::SchemaCreation.superclass.name
    checks << ActiveRecord::ConnectionAdapters::SchemaDumper.superclass.name
  when "threads"
    namespace = ActiveRecord::ConnectionAdapters::SQLite3
    gate = Queue.new
    threads = (%i[SchemaCreation TableDefinition SchemaDumper ExplainPrettyPrinter] * 4).map do |name|
      Thread.new do
        gate.pop
        namespace.const_get(name, false).name
      end
    end
    threads.size.times { gate << true }
    checks << Timeout.timeout(10) { threads.map(&:value) }
  else
    abort "Expected query, ddl, dump, explain, explicit or threads"
  end
end

output = {
  checks: checks.size,
  digest: Digest::SHA256.hexdigest(JSON.generate(checks)),
  helpers_after_crud: before,
  helpers_after_use: loaded_helpers
}
puts JSON.generate(output)
