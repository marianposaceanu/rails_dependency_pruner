# frozen_string_literal: true

require "json"

module PreforkModels
  class << self
    def prepare(mode, evidence)
      raise "Expected preloaded master" if Process.pid != 1
      names = JSON.parse(File.read("/private-models.json"))
      raise "Expected a JSON array of reviewed model names" unless names.is_a?(Array)
      raise "Expected at least one reviewed model" if names.empty?
      raise "Duplicate reviewed model" if names.uniq != names
      names.each do |name|
        raise "Expected a model name string" unless name.is_a?(String)
        raise "Invalid model constant" unless name.match?(/\A[A-Z]\w*(?:::[A-Z]\w*)*\z/)
      end

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      models = case mode
      when "lazy" then []
      when "classes", "generated"
        names.map do |name|
          model = name.constantize
          raise "Expected a model class" unless model.is_a?(Class)
          raise "Expected an Active Record subclass" unless model < ActiveRecord::Base
          model
        end
      else
        raise "Unknown model experiment"
      end
      methods_before = generated_methods(models)
      models.each(&:define_attribute_methods) if mode == "generated"
      methods_after = generated_methods(models)
      ActiveRecord::Base.connection_handler.clear_all_connections!
      verify_disconnected!
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      sample = {
        master_pid: Process.pid, mode: mode, models_reviewed: names.size,
        models_resolved: models.size, methods_before: methods_before, methods_after: methods_after,
        setup_ms: (elapsed * 1000).round(2)
      }
      File.open(File.join(evidence, "model-warmup.json"), "wx") { |file| file.write(JSON.generate(sample)) }
    rescue StandardError => error
      # Puma handles ordinary hook exceptions by logging and continuing the boot.
      abort "Model warmup failed (#{error.class})"
    end

    def before_worker_fork(evidence)
      raise "Fork check outside the master" if Process.pid != 1
      handler = ActiveRecord::Base.connection_handler
      handler.clear_all_connections! if handler.connection_pool_list.any?(&:connected?)
      verify_disconnected!
      File.open(File.join(evidence, "model-forks.jsonl"), "a") { |file| file.puts(JSON.generate(master_pid: Process.pid)) }
    rescue StandardError => error
      abort "Pre-fork connection check failed (#{error.class})"
    end

    private

    def generated_methods(models)
      models.sum { |model| model.instance_variable_get(:@generated_attribute_methods)&.instance_methods(false)&.size.to_i }
    end

    def verify_disconnected!
      pools = ActiveRecord::Base.connection_handler.connection_pool_list
      raise "Active Record pool still connected before fork" if pools.any?(&:connected?)
    end
  end
end
