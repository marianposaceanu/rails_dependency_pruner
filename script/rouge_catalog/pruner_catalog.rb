# frozen_string_literal: true

require_relative "pruner_index"

module Rouge
  module PrunerCatalog
    WARM_TAGS = Lexer.instance_eval { registry.keys.to_set.freeze }

    class << self
      def complete!
        return if @complete || @loading_thread == Thread.current
        require_relative "pruner_all_lexers"
      end

      def load_all
        @loading_thread = Thread.current
        yield
        Lexer.instance_eval do
          # A warm lexer may have registered earlier than in the stock glob.
          ordered = TAG_ORDER.to_h { |tag| [tag, registry.fetch(tag)] }
          registry.replace(ordered.merge(registry))
          @all = nil
        end
        @complete = true
      ensure
        @loading_thread = nil
      end
    end

    module Lookup
      def find(name)
        tag = name.to_s
        PrunerCatalog.complete! unless WARM_TAGS.include?(tag)
        super(tag)
      end

      def all
        PrunerCatalog.complete!
        super
      end

      protected

      def register(name, lexer)
        PrunerCatalog.complete! unless BUILTIN_NAMES.include?(lexer.name)
        super
      end
    end
  end

  PrunerCatalog::LEXER_FILES.each do |name, path|
    next if Lexers.const_defined?(name, false)
    Lexers.autoload(name, File.expand_path(path, __dir__))
  end
  Lexer.singleton_class.prepend(PrunerCatalog::Lookup)
end
