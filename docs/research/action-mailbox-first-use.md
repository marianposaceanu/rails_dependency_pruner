# Action Mailbox must work when Rails loads first

Stock Action Mailbox requires its mail extensions, which in turn load Mail. A caller can therefore require `action_mailbox` and immediately call `Mail.from_source`. In v0.5.0, opting into `--lazy-requires action_mailbox/mail_ext` could skip both the extensions and the underlying library. In a fresh Ruby 4.0.10 process that boot order raised `NameError` for `Mail`. Requiring `mail` first hid the bug. [Rails extension loader](https://github.com/rails/rails/blob/v8.1.4.1/actionmailbox/lib/action_mailbox/mail_ext.rb) · [Rails message parser](https://github.com/rails/rails/blob/v8.1.4.1/actionmailbox/lib/action_mailbox/mail_ext/from_source.rb)

**v0.5.1 preserves both boot orders.** When the profile defers the extension, it loads Mail and registers wrappers for the Rails operations. The first call loads Rails' original implementations. Address equality is one of those operations. Two independently constructed addresses with identical text compare equal with Action Mailbox loaded. We reproduced a false comparison when the old loader handled equality before any other Mail operation. [Rails address equality](https://github.com/rails/rails/blob/v8.1.4.1/actionmailbox/lib/action_mailbox/mail_ext/address_equality.rb) · [Pruner loader](../../lib/rails_dependency_pruner/action_mailbox_lazy_loader.rb)

A concurrent check also showed twelve `loaded_lazy` events for one underlying require. The fix lets Ruby serialize the require, then records which caller actually loaded the file. The regression test boots both ways in fresh processes, checks that the extension is still deferred, starts eight simultaneous first comparisons, parses a real message and verifies the recipients and single load event. [Regression test](../../test/rails_dependency_pruner_test.rb)

Testing explicit RubyGems activation uncovered a second boot issue. With `gem "rails"` called before the opt-in hook, the old `require_relative` wrapper could re-enter RubyGems' own dependency lookup and exhaust the stack. The wrapper now resolves the caller's path and invokes the original relative loader. The regression checks first load, repeated load, a missing sibling's `LoadError` and a planned skip. [Early boot require hooks](../../lib/rails_dependency_pruner/early_boot.rb)

Bootsnap introduced another ordering case. When installed after the pruner hook, its load-path cache could remember the deferred require before the file had run. The first mail operation now goes through the require implementation the pruner captured at installation, so Ruby can load the file once. We verified delivery through the real relay with Bootsnap installed both before and after the hook. [Bootsnap load-path cache](https://github.com/rails/bootsnap#path-pre-scanning)

We also submitted a synthetic message through Rails' authenticated relay in an isolated app. Across stock Rails, v0.5.0 and v0.5.1, with both load orders, the relay returned HTTP 204, Active Storage preserved all 119 bytes on disk and the inline routing job delivered the expected message to a real mailbox. That path happens to load Mail again in the inbound email model, which masked the v0.5.0 bug. The direct first-use check exposes it. The fixture uses disposable SQLite and disk storage. External mail transport and queue services are separate deployment checks. [Repeatable ingress probe](../../script/rails_mailbox_ingress.rb)

```sh
bundle exec ruby -Itest test/rails_dependency_pruner_test.rb -n /early_boot_lazy_loads_action_mailbox/
bundle exec ruby -Ilib script/rails_mailbox_ingress.rb stock rails-first
bundle exec ruby -Ilib script/rails_mailbox_ingress.rb profile rails-first
bundle exec ruby -Ilib script/rails_mailbox_ingress.rb profile mail-first
bundle exec ruby -Ilib script/rails_mailbox_ingress.rb profile rails-first bootsnap-before
bundle exec ruby -Ilib script/rails_mailbox_ingress.rb profile rails-first bootsnap-after
```

This patch corrects the behavior of an existing opt-in. The SQLite comparison used the v0.5.0 pruner on both sides. In a separate five-pair v0.5.1 rehearsal of the existing profile, the full workload saved 12.01 MiB per process against ordinary Rails in the same image. Shadow, canary, production pin and disable-and-restart rollback checks passed. For a production release using inbound mail, exercise the actual mailbox ingestion, storage and routing path in that release. [Coverage manifest](../coverage-manifest.md) · [Rails-only memory comparison](rails-worker-replacement.md)
