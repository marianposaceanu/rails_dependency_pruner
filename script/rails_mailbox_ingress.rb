# frozen_string_literal: true

require "base64"
require "fileutils"
require "json"
require "logger"
require "tmpdir"

usage = "Usage: ruby -Ilib script/rails_mailbox_ingress.rb stock|profile rails-first|mail-first [bootsnap-before|bootsnap-after]"
mode, order, bootsnap = ARGV
abort usage if !(2..3).cover?(ARGV.size)
abort usage unless %w[stock profile].include?(mode)
abort usage unless %w[rails-first mail-first].include?(order)
abort usage if bootsnap && !%w[bootsnap-before bootsnap-after].include?(bootsnap)
abort "Use CRuby 4.x" if RUBY_ENGINE != "ruby" || !RUBY_VERSION.start_with?("4.")

ENV.delete_if { |key, _| key.start_with?("RAILS_DEPENDENCY_PRUNER_") }
ENV["RAILS_ENV"] = "test"
ENV["RAILS_INBOUND_EMAIL_PASSWORD"] = "fixture-secret"
Dir.mktmpdir("rails-mailbox-") do |dir|
  ENV["DATABASE_URL"] = "sqlite3:#{dir}/test.sqlite3"
  ENV["BOOTSNAP_CACHE_DIR"] = File.join(dir, "cache")
  require "bootsnap/setup" if bootsnap == "bootsnap-before"
  require "mail" if order == "mail-first"
  if mode == "profile"
    profile = File.join(dir, "profile.json")
    File.write(profile, JSON.generate(
      mode: "boot_prune",
      extreme_boot: { lazy_require_paths: ["action_mailbox/mail_ext"] },
      pruning: { disabled_require_paths: [], disabled_railties: [] }
    ))
    ENV["RAILS_DEPENDENCY_PRUNER_PROFILE"] = profile
    ENV["RAILS_DEPENDENCY_PRUNER_MODE"] = "boot_prune"
    require "rails_dependency_pruner/early_boot"
  end
  require "bootsnap/setup" if bootsnap == "bootsnap-after"
  require "action_mailbox"
  available = Object.const_defined?(:Mail)
  deferred = !$LOADED_FEATURES.any? { |path| path.end_with?("/action_mailbox/mail_ext.rb") }

  require "rails"
  abort "Use Rails 8.1.4.1" if Rails.version != "8.1.4.1"
  require "active_record/railtie"
  require "active_job/railtie"
  require "action_mailbox/engine"

  FileUtils.mkdir_p(File.join(dir, "config"))
  File.write(File.join(dir, "config/routes.rb"), "Rails.application.routes.draw {}\n")
  File.write(File.join(dir, "config/storage.yml"), JSON.generate(local: { service: "Disk", root: File.join(dir, "storage") }))
  class InboundProbeApplication < Rails::Application
  end

  application = InboundProbeApplication
  application.config.root = dir
  application.config.eager_load = false
  application.config.secret_key_base = "a" * 64
  application.config.logger = Logger.new(File::NULL)
  application.config.active_job.queue_adapter = :inline
  application.config.active_storage.service = :local
  application.config.action_mailbox.ingress = :relay
  application.config.action_mailbox.incinerate = false
  application.config.action_dispatch.show_exceptions = :none
  application.initialize!

  ActiveRecord::Migration.verbose = false
  require File.join(Gem.loaded_specs.fetch("activestorage").full_gem_path, "db/migrate/20170806125915_create_active_storage_tables")
  require File.join(Gem.loaded_specs.fetch("actionmailbox").full_gem_path, "db/migrate/20180917164000_create_action_mailbox_tables")
  CreateActiveStorageTables.migrate(:up)
  CreateActionMailboxTables.migrate(:up)
  class ApplicationMailbox < ActionMailbox::Base
    routing "relay@example.test" => :fixture
  end
  class FixtureMailbox < ApplicationMailbox
    class << self
      attr_accessor :delivered
    end

    def process
      self.class.delivered = [mail.to, mail.subject, mail.body.decoded.strip]
    end
  end

  source = ["From: sender@example.test", "To: relay@example.test", "Subject: Probe",
            "Message-ID: <fixture@example.test>", "", "fixture body", ""].join("\r\n")
  response = Rack::MockRequest.new(application).post(
    "/rails/action_mailbox/relay/inbound_emails",
    "CONTENT_TYPE" => "message/rfc822",
    "HTTP_AUTHORIZATION" => "Basic #{Base64.strict_encode64("actionmailbox:fixture-secret")}",
    input: source
  )
  raise "Unexpected HTTP #{response.status}" if response.status != 204
  inbound = ActionMailbox::InboundEmail.sole
  raise "Wrong source bytes" unless inbound.raw_email.download == source
  raise "Wrong storage" unless inbound.raw_email.blob.service.is_a?(ActiveStorage::Service::DiskService)
  raise "Wrong status" unless inbound.delivered?
  expected = [["relay@example.test"], "Probe", "fixture body"]
  raise "Wrong delivery" unless FixtureMailbox.delivered == expected
  raise "Wrong message ID" unless inbound.message_id == "fixture@example.test"
  puts JSON.generate(
    http: response.status, delivered: inbound.delivered?, mail_available_after_require: available,
    initially_deferred: deferred, raw_bytes: source.bytesize, attachments: ActiveStorage::Attachment.count
  )
  raise "Unexpected initial extension state" if deferred != (mode == "profile")
  raise "Mail was unavailable after require" unless available
end
