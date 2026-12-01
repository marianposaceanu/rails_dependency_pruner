# frozen_string_literal: true

require "active_support/notifications"

# Per-worker diagnostics for an already-warm Rails process. No event payload is stored.
module RailsWarmActivity
  EVENTS = {
    "render_template.action_view" => "templates",
    "render_partial.action_view" => "partials",
    "render_collection.action_view" => "collections",
    "render_layout.action_view" => "layouts",
    "instantiation.active_record" => "instantiations"
  }.freeze

  class Cohort
    LIMIT = 128

    def initialize(method, scope)
      @keys = ObjectSpace::WeakMap.new
      @sampled = 0
      @stopped = false
      @lock = Mutex.new
      @trace = TracePoint.new(:return) do |event|
        observe(event.self) if Thread.current[scope].to_i.positive?
      end
      @trace.enable(target: method)
    end

    def stop
      @lock.synchronize do
        @stopped = true
        @trace.disable
      end
    end

    def snapshot
      @lock.synchronize do
        live = 0
        # WeakMap#size can include entries whose keys were collected.
        @keys.each_key { live += 1 }
        { "sampled" => @sampled, "live" => live }
      end
    end

    private

    def observe(object)
      @lock.synchronize do
        return if @stopped || @sampled == LIMIT || @keys.key?(object)
        @keys[object] = true
        @sampled += 1
        @trace.disable if @sampled == LIMIT
      end
    end
  end

  class Recorder
    def initialize(cohorts:)
      @counts = EVENTS.values.to_h { |key| [key, 0] }
      @counts.merge!("result_rows" => 0, "collection_items" => 0, "unsized_collections" => 0)
      @lock = Mutex.new
      @active = true
      @subscriptions = []
      if cohorts
        @cohorts = {}
        if ActiveRecord.autoload?(:Base) || ActionView.autoload?(:OutputBuffer)
          raise "Warm Active Record and Action View before starting the cohort probe"
        end
        @cohorts["records"] = Cohort.new(
          ActiveRecord::Base.instance_method(:init_with_attributes), :pruner_warm_instantiating
        )
        @cohorts["output_buffers"] = Cohort.new(
          ActionView::OutputBuffer.instance_method(:initialize), :pruner_warm_rendering
        )
      end
      EVENTS.each_key { |name| @subscriptions << ActiveSupport::Notifications.subscribe(name, self) }
    rescue StandardError
      stop
      raise
    end

    # ActiveSupport's evented subscriber avoids constructing a timing Event.
    def start(name, _id, _payload)
      return unless @cohorts
      scope = scope_for(name)
      Thread.current[scope] = Thread.current[scope].to_i + 1
    end

    def finish(name, _id, payload)
      if @cohorts
        scope = scope_for(name)
        Thread.current[scope] -= 1
      end
      @lock.synchronize do
        return unless @active
        @counts[EVENTS.fetch(name)] += 1
        case name
        when "instantiation.active_record"
          @counts["result_rows"] += payload.fetch(:record_count)
        when "render_collection.action_view"
          count = payload[:count]
          if count
            @counts["collection_items"] += count
          else
            @counts["unsized_collections"] += 1
          end
        end
      end
    end

    def snapshot
      counts = @lock.synchronize { @counts.dup }
      counts["memory_store"] = memory_store
      counts["cohorts"] = @cohorts.transform_values(&:snapshot) if @cohorts
      counts
    end

    def stop
      @lock.synchronize { @active = false }
      @subscriptions.each { |subscription| ActiveSupport::Notifications.unsubscribe(subscription) }
      @subscriptions.clear
      @cohorts&.each_value(&:stop)
    end

    private

    def scope_for(name)
      name == "instantiation.active_record" ? :pruner_warm_instantiating : :pruner_warm_rendering
    end

    def memory_store
      store = Rails.cache
      return unless store
      # Check the existing instance without autoloading an unused cache provider.
      return unless store.class.ancestors.any? { |klass| klass.name == "ActiveSupport::Cache::MemoryStore" }
      store.synchronize do
        {
          "entries" => store.instance_variable_get(:@data).size,
          "accounted_bytes" => store.instance_variable_get(:@cache_size)
        }
      end
    end
  end

  class << self
    def start!(cohorts: false)
      @recorder&.stop
      @recorder = Recorder.new(cohorts: cohorts)
      nil
    end

    def snapshot
      @recorder.snapshot
    end

    def stop!
      @recorder.stop
      snapshot
    end
  end
end
