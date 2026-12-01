# frozen_string_literal: true

require "digest"
require "json"
require "pathname"

module RailsDependencyPruner
  module SourceDigest
    PREFIX = "sha256:"

    module_function

    def local_component_roots(app_root)
      root = Pathname.new(app_root)
      engines = root.glob("engines/*").select(&:directory?)
      local_gems = root.glob("vendor/*/*.gemspec").map(&:dirname)
      local_gems.delete(root.join("vendor/bundle"))
      (engines + local_gems).uniq.sort
    end

    def file(path)
      pathname = Pathname.new(path)
      return unless pathname.file?

      "#{PREFIX}#{Digest::SHA256.file(pathname).hexdigest}"
    end

    def for_paths(paths, root:)
      root = File.expand_path(root)
      prefix = root.end_with?(File::SEPARATOR) ? root : root + File::SEPARATOR
      # Share the read buffer across files. Production boot checks the entire
      # manifest before the application's normal garbage collection begins.
      buffer = String.new(encoding: Encoding::BINARY)
      digest = Digest::SHA256.new
      entries = paths.filter_map do |path|
        absolute_path = File.expand_path(path)
        next unless File.file?(absolute_path)

        relative = if absolute_path.start_with?(prefix)
          absolute_path.delete_prefix(prefix)
        else
          Pathname.new(absolute_path).relative_path_from(Pathname.new(root)).to_s
        end
        File.open(absolute_path, "rb") do |file|
          while file.read(16_384, buffer)
            digest.update(buffer)
          end
        end
        [relative, digest.hexdigest!]
      end

      digest_entries(entries.sort_by(&:first))
    end

    def for_named_paths(paths)
      entries = paths.map do |name, path|
        pathname = Pathname.new(path)
        next unless pathname.file?

        [name.to_s, Digest::SHA256.file(pathname).hexdigest]
      end.compact.sort_by(&:first)

      digest_entries(entries)
    end

    def digest_entries(entries)
      "#{PREFIX}#{Digest::SHA256.hexdigest(JSON.generate(entries))}"
    end
  end
end
