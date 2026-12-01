# frozen_string_literal: true

module RailsDependencyPruner
  module StaticFilePaths
    MAX_PATHS = 128

    module_function

    # Only reviewed, literal public paths are retained. The table never grows
    # from request data and contains no query strings, cookies or headers.
    def reviewed_paths(entries)
      paths = entries.filter_map do |entry|
        next unless %w[GET HEAD].include?(entry["method"])

        path = entry.fetch("path").split("?", 2).first
        next if path.nil? || path.bytesize > 512
        next unless path.match?(%r{\A/[a-zA-Z0-9_./-]*\z})
        next if path.split("/").intersect?(%w[. ..])

        path
      end
      paths.uniq.sort.first(MAX_PATHS)
    end

    # Rails still negotiates paths, serves files and checks permissions. Only
    # the allocation of absolute filenames on repeated misses is avoided.
    def install!(public_root, paths)
      return if paths.empty?

      require "action_dispatch/middleware/static"
      spec = Gem.loaded_specs.fetch("actionpack")
      return if spec.version < Gem::Version.new("8.0") || spec.version >= Gem::Version.new("8.2")

      handler = ::ActionDispatch::FileHandler
      predicate = handler.instance_method(:file_readable?) if handler.private_method_defined?(:file_readable?)
      stock_source = File.join(spec.full_gem_path, "lib/action_dispatch/middleware/static.rb")
      return if predicate&.owner != handler || predicate.source_location&.first != stock_source

      root = public_root.to_s.chomp("/").b.freeze
      names = {}
      paths.each do |path|
        base = path.chomp("/")
        [base, "#{base}.html", "#{base}/index.html"].each do |candidate|
          ["", ".br", ".gz"].each do |suffix|
            relative = candidate + suffix
            absolute = File.join(root, relative.b).freeze
            names[relative] = absolute unless File.exist?(absolute)
          end
        end
      end
      return if names.empty?

      handler.prepend(missing_file_lookup(root, names.freeze))
    end

    def missing_file_lookup(root, names)
      Module.new do
        define_method(:file_readable?) do |path|
          if @root == root
            absolute = names[path]
            return false if absolute && !File.exist?(absolute)
          end
          super(path)
        end
        private :file_readable?
      end
    end
  end
end
