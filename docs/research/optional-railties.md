# Which Rails engines are worth reviewing?

Action Cable (WebSockets), Action Mailbox (inbound email) and Action Text (rich text) are reasonable candidates to inspect in an individual app. Rails' generator offers opt-outs for all three. A Railtie is Rails' registration point for framework initialization, middleware and tasks. A gem in the lockfile tells you little about which of those responsibilities your deployment uses. [Rails app generator](https://github.com/rails/rails/blob/v8.1.4.1/railties/lib/rails/generators/rails/app/app_generator.rb) · [Rails::Railtie](https://api.rubyonrails.org/classes/Rails/Railtie.html)

## What six public applications load

We read the pinned `config/application.rb` in six public Rails applications. Four explicitly list framework requires. Among those four, **zero directly require Action Cable, zero directly require Action Text and one directly requires Action Mailbox**. All four directly require Action Mailer for outbound email. Two other apps require `rails/all`, which requests every installed engine. Dependencies can also load a framework later. This small, nonrandom sample measures boot declarations. It cannot establish how common a feature is across production Rails traffic.

| Public application | Action Cable | Action Mailbox | Action Text | Pinned boot source |
| --- | --- | --- | --- | --- |
| Lobsters | Commented out | Required | Commented out | [Source](https://github.com/lobsters/lobsters/blob/915a4a40f05d78fa7c5c50bfac72501a1c52fe7e/config/application.rb) |
| Discourse | Unlisted | Unlisted | Unlisted | [Source](https://github.com/discourse/discourse/blob/1862c7adf07005981b026e3a0a3c000f05d07f70/config/application.rb) |
| Mastodon | Commented out | Commented out | Commented out | [Source](https://github.com/mastodon/mastodon/blob/56258cf6d278de3e7f16dd27d279bf33a1a53d15/config/application.rb) |
| RubyGems.org | Commented out | Commented out | Commented out | [Source](https://github.com/rubygems/rubygems.org/blob/805db53e6b5e7ea1aa3068f9a9c02edb65a3e828/config/application.rb) |
| OpenStreetMap website | rails/all | rails/all | rails/all | [Source](https://github.com/openstreetmap/openstreetmap-website/blob/06729c3a196da127488a5552383b74e80c5d703c/config/application.rb) |
| Chatwoot | rails/all | rails/all | rails/all | [Source](https://github.com/chatwoot/chatwoot/blob/b0d70aa345480cf0794245c187e87cc8e50bb7de/config/application.rb) |

## What a generated no-op does

`plan --noop-railties` accepts a reviewed list in version 2 of the coverage manifest. Here an app owner has reviewed inbound email and marked Action Mailbox as unused.

```yaml
optional_railties:
  review_required: false
  unused: [actionmailbox]
```

Generate the plan with the app's unpruned runtime evidence. Inspect `extreme_boot.noop_railties` in the resulting profile. The planner requires an existing omission and checks source, configuration, workload declarations, routes and middleware. An empty reviewed list generates no markers. A conflict names the engine and stops planning. [Coverage manifest](../coverage-manifest.md)

```text
Reviewed unused engine + matching boot omission
                       |
           source and runtime checks
                   /        \
              conflict       pass
                 |             |
           reject plan     declarative engine require
                               |
                         register empty Railtie
```

When a pinned canary reaches the ordinary Rails boot require, the gem registers an empty class such as `RailsDependencyPruner::NoopRailties::ActionMailboxRailtie`. It is visible in the Rails railtie registry. The original framework supplies its own routes, jobs and application APIs only when it is loaded. Later attempts to require an omitted engine are reported and blocked in canary. Shadow uses the real engines. Disabling the pruner and restarting restores ordinary Rails. The integration test exercises all three cases through a real `rails/all` boot. [Runtime test](../../test/rollout_runtime_test.rb)

## What the smaller Rails app showed

A generated Rails application used SQLite, `rails/all`, a single Rack health endpoint and production settings with eager loading disabled. We ran CRuby 4.0.10 and Rails 8.1.4.1 on macOS arm64. Each of the six orderings of the three variants ran once. Each fresh process served 20 checked health requests. Both omission variants used pinned diagnostic canaries. We counted distinct route path patterns and sampled RSS after a full GC.

| Per-process median | Ordinary Rails | Omit three engines | Omit them and register markers |
| --- | ---: | ---: | ---: |
| Generated railties | 0 | 0 | 3 |
| Loaded Ruby features | 1,552 | 1,460 | 1,461 |
| Objects allocated through the requests and route count | 334,470 | 324,183 | 327,514 |
| Live slots after GC | 211,668 | 201,895 | 202,117 |
| RSS after GC | 103.83 MiB | 88.77 MiB | 89.07 MiB |
| Distinct route paths | **23** | **10** | **10** |

**All 360 health checks passed, yet omitting the engines removed 13 paths.** Adding the markers cost another 0.30 MiB compared with omission alone. Repeating `plan` with runtime evidence from ordinary Rails refused **each** engine when requested individually. Simply passing a health check would have missed the behavior change.

The separate application release rehearsal retained all twelve indexed Rails components and generated zero markers. Its measured memory reduction came from the other boot changes. [v0.5.0 production rehearsal](release-0.5.0.md)
