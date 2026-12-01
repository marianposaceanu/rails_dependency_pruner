# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "json"

class RolloutRuntimeTest < Minitest::Test
  include ReleaseProfileFixture

  LIB = File.expand_path("../lib", __dir__)

  def setup
    @app = Pathname(Dir.mktmpdir)
    @app.join("config").mkpath
    boot = @app.join("config/boot.rb")
    boot.write("require \"bundler/setup\"\n# Boot cache setup goes here.\n")
    shim = RailsDependencyPruner::Apply::EarlyBootPatch.new(app_root: @app)
    _, error, status = Open3.capture3("git", "apply", "-", chdir: @app, stdin_data: shim.source)
    assert status.success?, error
    @app.join("config/application.rb").write(<<~APP)
      require_relative "boot"
      require "rails"
      require "action_controller/railtie"
      require "active_job/railtie"
      require "action_cable/engine"
      require "rails_dependency_pruner"
      class ProbeApplication < Rails::Application
        config.root = File.expand_path("..", __dir__)
        config.eager_load = false
        config.secret_key_base = "secret" * 20
        config.hosts.clear
      end
      class ProbeJob < ActiveJob::Base
        def perform
          RailsDependencyPruner::EarlyBoot.current_phase
        end
      end
    APP
    @app.join("config/routes.rb").write(<<~'ROUTES')
      Rails.application.routes.draw do
        get "/phase" => ->(_env) {
          job_phase = ProbeJob.perform_now
          [200, {}, ["#{RailsDependencyPruner::EarlyBoot.current_phase}/#{job_phase}"]]
        }
      end
    ROUTES
    @profile_path = @app.join("config/rails_dependency_pruner_profile.json")
    @profile = RailsDependencyPruner::Profile.new(
      "schema_version" => 3,
      "mode" => "boot_prune",
      **deployment_context(@app, rails_env: "test"),
      "pruning" => { "disabled_railties" => ["action_cable/engine"] },
      "extreme_boot" => { "lazy_gems" => ["rack-mini-profiler"] },
      "expected_events" => [{ "action" => "pruned_railtie", "phase" => "boot", "path" => "action_cable/engine" }],
      "safety" => { "production_allowed" => false },
      "safety_policy" => RailsDependencyPruner::SafetyPolicy.defaults,
      "unexpected_event_policy" => "fail_in_canary_report_in_production"
    )
    RailsDependencyPruner::ProfileSchema.set_profile_id(@profile.payload, @profile.digest)
    @profile.write(@profile_path)
  end

  def teardown
    FileUtils.remove_entry(@app)
  end

  def test_shadow_preserves_frameworks_and_gems
    assert_equal [true, false, "request/job"], probe("shadow")
  end

  def test_production_defaults_to_observation_when_mode_is_unset
    stdout, error, status = run_app(nil, rails_env: "production")
    assert status.success?, error
    assert_equal [true, false, "request/job"], JSON.parse(stdout.lines.last)
  end

  def test_the_final_route_matcher_is_warm_before_the_first_production_request
    @profile.payload.merge!(deployment_context(@app, rails_env: "production"))
    @profile.payload.fetch("extreme_boot")["warm_router"] = true
    RailsDependencyPruner::ProfileSchema.set_profile_id(@profile.payload, @profile.digest)
    @profile.write(@profile_path)
    script = <<~RUBY_SCRIPT
      require_relative "config/application"
      Rails.application.initialize!
      drawn_routes = Rails.application.routes.router.routes
      puts JSON.generate(!drawn_routes.instance_variable_get(:@simulator).nil?)
    RUBY_SCRIPT
    { "canary" => true, "shadow" => false }.each do |mode, warmed|
      stdout, error, status = run_app(mode, rails_env: "production", script: script)
      assert status.success?, error
      assert_equal warmed, JSON.parse(stdout.lines.last)
    end
  end

  def test_generated_optional_railties_on_a_real_rails_all_boot
    application = @app.join("config/application.rb")
    source = application.read.sub(/require "rails".*?require "action_cable\/engine"/m, 'require "rails/all"')
    application.write(source)
    @app.join("config/database.yml").write("test:\n  adapter: sqlite3\n  database: ':memory:'\n")
    coverage = @app.join("config/coverage.yml")
    coverage.write(<<~YAML)
      version: 2
      rails_env: test
      optional_railties:
        review_required: false
        unused: [actioncable, actionmailbox, actiontext]
    YAML
    command = [
      Gem.ruby, File.expand_path("../exe/rails-dependency-pruner", __dir__), "plan",
      "--app", @app.to_s, "--coverage", coverage.to_s, "--frameworks", "actioncable,actionmailbox,actiontext",
      "--noop-railties", "--profile", @profile_path.to_s,
    ]
    _, error, status = Open3.capture3(*command)
    assert status.success?, error
    @profile = RailsDependencyPruner::Profile.load(@profile_path)
    assert_equal %w[action_cable/engine action_mailbox/engine action_text/engine], @profile.payload.dig("extreme_boot", "noop_railties")
    assert_includes @profile.payload.fetch("transforms").map { |transform| transform.fetch("id") }, "noop_railties"

    script = <<~'RUBY_SCRIPT'
      require_relative "config/application"
      Rails.application.initialize!
      require "rack/mock"
      response = Rack::MockRequest.new(Rails.application).get("/phase")
      railties = Rails.application.railties.select { |r| r.class.name.start_with?("RailsDependencyPruner::NoopRailties::") }
      real = [defined?(ActionCable::Engine), defined?(ActionMailbox::Engine), defined?(ActionText::Engine)]
      begin
        require "action_cable/engine"
        late = "loaded"
      rescue RailsDependencyPruner::EarlyBoot::DisabledRequireError, RailsDependencyPruner::EarlyBoot::UnexpectedEventError
        late = "blocked"
      end
      puts JSON.generate([railties.map { |r| r.class.name.split("::").last }.sort, railties.all? { |r| r.initializers.empty? }, real.compact.size, response.status, late])
    RUBY_SCRIPT
    cases = [
      ["canary", false, [%w[ActionCableRailtie ActionMailboxRailtie ActionTextRailtie], true, 0, 200, "blocked"]],
      ["shadow", false, [[], true, 3, 200, "loaded"]],
      ["production", true, [[], true, 3, 200, "loaded"]],
    ]
    cases.each do |mode, rollback, expected|
      stdout, error, status = run_app(mode, rollback: rollback, script: script)
      assert status.success?, error
      assert_equal expected, JSON.parse(stdout.lines.last)
    end

    @profile.payload.fetch("extreme_boot").fetch("noop_railties").pop
    RailsDependencyPruner::ProfileSchema.set_profile_id(@profile.payload, @profile.digest)
    @profile.write(@profile_path)
    output, _, status = Open3.capture3(
      Gem.ruby, File.expand_path("../exe/rails-dependency-pruner", __dir__), "verify", "--production",
      "--app", @app.to_s, "--coverage", coverage.to_s, "--profile", @profile_path.to_s,
      "--frameworks", "actioncable,actionmailbox,actiontext", "--json",
    )
    refute status.success?
    assert_includes JSON.parse(output).fetch("errors"), "Production no-op railties differ from the reviewed boot omissions"
  end

  def test_pinned_canary_omits_framework_and_tracks_nested_job_phase
    assert_equal [false, true, "request/job"], probe("canary")
  end

  def test_rollback_restores_standard_boot_with_all_switches_enabled
    assert_equal [true, false, "boot/boot"], probe("production", rollback: true)
  end

  def test_stale_application_source_prevents_canary_boot
    @app.join("config/routes.rb").open("a") { |file| file.puts "# edited after planning" }
    _, error, status = run_app("canary")
    refute status.success?
    assert_includes error, "Deployed application source differs"
  end

  def test_legacy_approved_schema_is_rejected_with_its_correct_pin
    @profile.payload["schema_version"] = 2
    @profile.payload["safety"] = { "production_allowed" => true }
    assert_rejected_profile("production", "require a schema 3 profile")
    assert_equal 2, RailsDependencyPruner::Profile.load(@profile_path).schema_version
  end

  def test_old_verifier_cannot_authorize_current_release
    @profile.payload["safety"] = { "production_allowed" => true, "verifier_version" => "0.1.0" }
    assert_rejected_profile("production", "require verification by")
  end

  def test_draft_canary_requires_source_fingerprint
    @profile.payload["fingerprints"].delete("source_manifest_sha256")
    assert_rejected_profile("canary", "require a deployment source fingerprint")
  end

  def test_draft_canary_requires_complete_environment
    @profile.payload["environment"].delete("platform")
    assert_rejected_profile("canary", "require a complete deployment environment")
  end

  def test_deployment_rejects_different_ruby_build
    @profile.payload["environment"]["ruby_patchlevel"] = RUBY_PATCHLEVEL + 1
    assert_rejected_profile("canary", "Deployment environment differs from the profile: ruby_patchlevel")
  end

  def test_deployment_rejects_different_startup_yjit_state
    @profile.payload["environment"]["startup_yjit_enabled"] = !RailsDependencyPruner::ReleaseEnvironment.yjit_enabled?
    assert_rejected_profile("canary", "Deployment environment differs from the profile: startup_yjit_enabled")
  end

  def test_deployment_rejects_different_vm_tuning
    @profile.payload["environment"]["ruby_vm_settings"] = { "RUBY_GC_HEAP_GROWTH_FACTOR" => "1.01" }
    assert_rejected_profile("canary", "Deployment environment differs from the profile: ruby_vm_settings")
  end

  private

  def assert_rejected_profile(mode, message)
    RailsDependencyPruner::ProfileSchema.set_profile_id(@profile.payload, @profile.digest)
    @profile.write(@profile_path)
    _, error, status = run_app(mode)
    refute status.success?
    assert_includes error, message
  end

  def probe(mode, rollback: false)
    stdout, error, status = run_app(mode, rollback: rollback)
    assert status.success?, error
    JSON.parse(stdout.lines.last)
  end

  def run_app(mode, rollback: false, rails_env: "test", script: nil)
    env = {
      "RAILS_ENV" => rails_env,
      "RAILS_DEPENDENCY_PRUNER_EARLY" => "1",
      "RAILS_DEPENDENCY_PRUNER_ENABLED" => "1",
      "RAILS_DEPENDENCY_PRUNER_MODE" => mode,
      "RAILS_DEPENDENCY_PRUNER_PROFILE" => @profile_path.to_s,
      "RAILS_DEPENDENCY_PRUNER_PROFILE_ID" => @profile.profile_id,
      "RAILS_DEPENDENCY_PRUNER_DISABLE" => rollback ? "1" : nil,
      "BUNDLE_GEMFILE" => ENV.fetch("BUNDLE_GEMFILE", File.expand_path("../Gemfile", __dir__))
    }
    script ||= <<~'RUBY_SCRIPT'
      require_relative "config/application"
      Rails.application.initialize!
      require "rack/mock"
      body = Rack::MockRequest.new(Rails.application).get("/phase").body
      puts JSON.generate([!!defined?(ActionCable::Engine), !!defined?(Rack::MiniProfiler), body])
    RUBY_SCRIPT
    Open3.capture3(env, Gem.ruby, "-I#{LIB}", "-rjson", "-e", script, chdir: @app)
  end
end

class RuntimeTelemetryTest < Minitest::Test
  def test_forked_worker_counts_events_beyond_the_sample_limit
    skip "fork is unavailable" unless Process.respond_to?(:fork)
    Dir.mktmpdir do |dir|
      profile = File.join(dir, "profile.json")
      output = File.join(dir, "events.json")
      File.write(profile, JSON.generate(
        "extreme_boot" => { "skip_railties" => %w[expected_feature unexpected_feature] },
        "expected_events" => [{ "action" => "skipped", "path" => "expected_feature" }]
      ))
      env = {
        "RAILS_DEPENDENCY_PRUNER_MODE" => "boot_prune",
        "RAILS_DEPENDENCY_PRUNER_PROFILE" => profile,
        "RAILS_DEPENDENCY_PRUNER_EARLY_OUTPUT" => output,
        "RAILS_DEPENDENCY_PRUNER_MAX_EVENT_SAMPLES" => "1"
      }
      script = <<~RUBY_SCRIPT
        require "rails_dependency_pruner/early_boot"
        require "expected_feature"
        pid = fork do
          require "expected_feature"
          require "unexpected_feature"
        end
        Process.wait(pid)
        puts pid
      RUBY_SCRIPT
      stdout, error, status = Open3.capture3(env, Gem.ruby, "-I#{RolloutRuntimeTest::LIB}", "-e", script)
      assert status.success?, error
      worker_report = "#{output}.#{Integer(stdout)}"
      worker = JSON.parse(File.read(worker_report))
      assert_equal 2, worker.fetch("events_count")
      assert_equal 1, worker.fetch("events_dropped_from_sample")
      assert_equal ["expected_feature"], worker.fetch("events").map { |event| event.fetch("path") }
      combined = RailsDependencyPruner::RuntimeEvidence.new(paths: [output, worker_report], index: nil).event_summary
      assert_equal 3, combined.fetch("events_count")
      assert_equal 1, combined.fetch("unexpected_events_count")
    end
  end
end
