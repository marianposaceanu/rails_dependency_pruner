# Rails version support

The gem currently targets Rails `8.x` apps on Ruby `4.x`.

## supported now

| surface | status |
| --- | --- |
| Ruby | `>= 4.0` and `< 5.0`. The real-app integration uses `4.0.10`. |
| Rails | gemspec allows `>= 8.0`, `< 9.0` |
| catalogs | versioned catalogs exist for Rails `8.0` and `8.1` |
| CI matrix | Required GitHub Actions jobs run Rails `8.0` and `8.1` on Ruby `4.0` |
| platforms measured | macOS arm64 and Linux arm64 |
| release rehearsal | mp-com-redux with synthetic SQLite data, production settings and real HTTP requests to a preloaded Puma cluster on Linux |
| large app benchmark | Lobsters copy under `tmp/lobsters-ruby405-rails813` |
| small app target | `generic_blog_app`, generic blog app |

## app shapes covered by static fixtures

The checked-in fixture matrix covers planner decisions for:

- minimal controller and Active Record model
- Active Record only
- Action Mailer
- Action Mailbox inbound mailboxes
- Active Storage attachment declarations
- Active Job
- Action Text
- Action Cable channel and mount
- mounted Rack or engine route
- eager-load true/false and boot-cache gem mode signals
- Puma single and clustered static config signals
- config-only job, mailer, storage, and cable adapter settings
- Sentry, Honeybadger, Rollbar, and Rack Mini Profiler integration signals
- third-party integration policy classes for `sentry-rails`, `sentry-ruby`,
  `honeybadger`, `rollbar`, and `rack-mini-profiler`
- native-heavy direct-use signals for `ruby-vips` and `nokogiri`

The planner fixtures assert keep/prune decisions. The doctor fixtures assert app
capability signals. The mp-com-redux rehearsal measures deployment, rollback,
request behavior, memory, object allocation and GC time. [Real-app results](mp-com-redux.md)

## not production-supported yet

- Rails `7.2` catalogs
- Linux x86_64 release measurements
- Falcon and Passenger deployment measurements
- Bootable Action Text and third-party observability sample apps beyond static fixtures

Production approval is app-specific. It requires reviewed coverage and rollback,
runtime evidence and measurement gates for the deployed configuration.
