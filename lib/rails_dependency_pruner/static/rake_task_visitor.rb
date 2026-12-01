# frozen_string_literal: true

require "prism"

module RailsDependencyPruner
  module Static
    class RakeTaskVisitor < Prism::Visitor
      attr_reader :tasks

      def self.tasks_in(path, relative_to:)
        visitor = new(path.relative_path_from(relative_to).to_s)
        Prism.parse_file(path.to_s).value.accept(visitor)
        visitor.tasks
      end

      def initialize(relative_path)
        @relative_path = relative_path
        @namespaces = []
        @tasks = []
      end

      def visit_call_node(node)
        return super if node.receiver

        name = literal_name(node.arguments&.arguments&.first)
        return super if name.nil?

        if node.name == :namespace && node.block.is_a?(Prism::BlockNode)
          @namespaces.push(name)
          node.block.accept(self)
          @namespaces.pop
        elsif node.name == :task
          @tasks << {
            "name" => (@namespaces + [name]).join(":"),
            "path" => @relative_path,
            "line" => node.location.start_line,
            "source" => node.location.slice.lines.first.strip,
          }
        else
          super
        end
      end

      private
        def literal_name(argument)
          if argument.is_a?(Prism::KeywordHashNode) || argument.is_a?(Prism::HashNode)
            pair = argument.elements.first
            argument = pair.key if pair.is_a?(Prism::AssocNode)
          end
          case argument
          when Prism::StringNode, Prism::SymbolNode
            argument.unescaped
          end
        end
    end
  end
end
