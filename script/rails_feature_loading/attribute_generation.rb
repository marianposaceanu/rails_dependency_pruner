# frozen_string_literal: true

require "json"

abort "Usage: ruby attribute_generation.rb PREPARED_WORKLOAD" unless ARGV.one?
models_at_boot = nil
generated = {}
trace = TracePoint.new(:return) do |event|
  case event.method_id
  when :initialize!
    next unless event.defined_class.name == "Rails::Application"

    models_at_boot = {}
    if defined?(ActiveRecord::Base) && !ActiveRecord.autoload?(:Base)
      models_at_boot = ActiveRecord::Base.descendants.to_h { |model| [model, true] }
    end
  when :define_attribute_methods
    next unless event.defined_class.name == "ActiveRecord::AttributeMethods::ClassMethods"
    next unless event.return_value == true

    model = event.self
    methods = model.instance_variable_get(:@generated_attribute_methods)
    generated[model] ||= {
      phase: models_at_boot ? "after_boot" : "boot",
      loaded_at_boot: models_at_boot&.key?(model),
      generated_methods: methods&.instance_methods(false)&.size.to_i
    }
  end
end
trace.enable { load File.expand_path(ARGV.fetch(0)) }
abort "Missing Rails initialization checkpoint" unless models_at_boot

counts = generated.values.group_by { |row| row.fetch(:phase) }.transform_values do |rows|
  {
    models: rows.size,
    models_already_loaded: rows.count { |row| row.fetch(:loaded_at_boot) },
    generated_methods: rows.sum { |row| row.fetch(:generated_methods) }
  }
end
puts JSON.generate(models_at_boot: models_at_boot.size, generation: counts)
