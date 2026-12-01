# frozen_string_literal: true

require "active_support/lazy_load_hooks"
require "objspace"

module SpinelTemplatePathStudy
  module NativeTemplatePath
    def virtual(name, prefix, partial)
      return super unless ObjectSpace.internal_class_of(name) == String
      return super unless ObjectSpace.internal_class_of(prefix) == String
      return super if name.encoding != Encoding::UTF_8 || prefix.encoding != Encoding::UTF_8
      return super if !true.equal?(partial) && !false.equal?(partial)

      SpinelTemplatePath.virtual(name, prefix, partial)
    end
  end

  def self.install!(extension)
    require File.realpath(extension)
    raise "Expected a compiled method" if SpinelTemplatePath.method(:virtual).source_location
    ActionView::TemplatePath.singleton_class.prepend(NativeTemplatePath)
  end

  def self.outcome(method, arguments)
    result = method.call(*arguments)
    [result.b, result.encoding, result.class, result.frozen?]
  rescue StandardError => error
    [error.class, error.message]
  end

  def self.count_calls!(output)
    require "json"
    counts = {guarded: 0, compiled: 0, rails: 0}
    trace = TracePoint.new(:call, :c_call) do |event|
      next unless event.method_id == :virtual

      if event.defined_class.equal?(NativeTemplatePath)
        counts[:guarded] += 1
      elsif defined?(SpinelTemplatePath) && event.self.equal?(SpinelTemplatePath)
        counts[:compiled] += 1
      elsif event.path.end_with?("/action_view/template_path.rb")
        counts[:rails] += 1
      end
    end
    trace.enable
    at_exit do
      trace.disable
      File.write(output, JSON.generate(counts))
    end
  end

  def self.check!(extension)
    require "action_view/template_path"
    require_relative "source"
    reference = ActionView::TemplatePath.method(:virtual)
    SpinelTemplatePathSource.read(reference.source_location.fetch(0))
    install!(extension)
    candidate = ActionView::TemplatePath.method(:virtual)
    custom_prefix = +"present"
    def custom_prefix.empty?
      true
    end

    subclass = Class.new(String).new("entry")
    names = ["", "item", "a/b", "_partial", "café", "x\0y", "x".b, "café".encode("ISO-8859-1"),
             "ascii".encode("US-ASCII"), +"item", "\xFF".dup.force_encoding("UTF-8"), subclass, :entry, nil]
    prefixes = ["", "items", "nested/items", "München", "a\0b", "x".b, "café".encode("ISO-8859-1"),
                "ascii".encode("US-ASCII"), custom_prefix, nil]
    flags = [true, false, nil, :preview]
    names.product(prefixes, flags).each do |arguments|
      expected = outcome(reference, arguments)
      actual = outcome(candidate, arguments)
      raise "Template path differs for #{arguments.inspect}" if actual != expected
    end
    threads = 4.times.map do
      Thread.new do
        2_000.times do
          raise "Concurrent result differs" if candidate.call("card", "items", true) != "items/_card"
        end
      end
    end
    threads.each(&:value)
    puts "#{names.size * prefixes.size * flags.size} input combinations and 8,000 concurrent calls passed"
  end
end

if $PROGRAM_NAME == __FILE__
  abort "Usage: ruby probe.rb PATH_TO_EXTENSION" if ARGV.size != 1
  SpinelTemplatePathStudy.check!(ARGV.first)
else
  arm = ENV.fetch("SPINEL_STUDY_ARM")
  raise "Expected control, native or audit" unless %w[control native audit].include?(arm)
  SpinelTemplatePathStudy.count_calls!(ENV.fetch("SPINEL_STUDY_COUNTS")) if arm == "audit"
  ActiveSupport.on_load(:action_view) do
    require "action_view/template_path"
    SpinelTemplatePathStudy.install!(ENV.fetch("SPINEL_STUDY_EXTENSION")) if arm != "control"
  end
end
