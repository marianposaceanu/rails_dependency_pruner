# Loading Active Record's schema helpers on first use

Some code that Rails loads to open a SQLite connection is needed only for a migration, schema dump or query plan. We changed two Active Record 8.1.4.1 adapter entry points to load those helpers when used. An isolated Ruby 4.0.10 process saved a median **0.55 MiB** in 12 matched CRUD comparisons on macOS arm64. The whole-app Linux rehearsal and Puma worker-replacement study measure how much survives realistic traffic. [Linux application and worker results](rails-worker-replacement.md)

## Why these files?

The stock abstract adapter requires the schema SQL compiler and the adapter schema dumper. The SQLite adapter also requires its own implementations, its table-definition class and an EXPLAIN formatter. Loading SQLite's table definition brings in the shared definition file. In a separate stock Rails boot trace, these seven files accounted for **1,054 surviving objects** and **266,818 bytes (260.56 KiB)** of shallow object size. RSS also includes VM memory, allocator pages and native mappings. [Stock abstract adapter](https://github.com/rails/rails/blob/v8.1.4.1/activerecord/lib/active_record/connection_adapters/abstract_adapter.rb) · [Stock SQLite adapter](https://github.com/rails/rails/blob/v8.1.4.1/activerecord/lib/active_record/connection_adapters/sqlite3_adapter.rb)

```text
Open SQLite connection --> register six Ruby autoloads
Ordinary CRUD          --> use connection, SQL and model code
Create or alter table  --> load SQL compiler and table definitions
Dump schema            --> load the two dumpers
Explain a query        --> load SQLite's plan formatter
```

The patch installs autoloads for those six constants and keeps the original Rails implementations. Two declarations needed fully qualified superclasses. For example, when Ruby autoloads the SQLite schema compiler, the unqualified name in its original superclass expression can resolve to the constant currently being loaded. Naming the abstract compiler explicitly fixes that first-use failure. [Four-file patch](../../script/rails_feature_loading/active-record-ddl-8.1.4.1.patch)

## What still works?

We used a fresh process for each mode, with an in-memory SQLite database. Raw SQL created the initial table to represent an existing deployment. Each run then created, updated, aggregated and deleted rows through an Active Record model. Stock loaded all seven helpers by the end of CRUD. The candidate loaded zero. Stock and candidate produced identical result digests in all six modes. [Runnable compatibility probe](../../script/rails_feature_loading/check.rb)

| Operation after CRUD | Candidate helper files loaded | Behavior compared |
| --- | ---: | --- |
| Read column metadata and issue an ordinary query | 0 | Column names, types and scalar result |
| Create, alter and drop a table | 4 | Column rename, indexes, uniqueness, foreign key and table removal |
| Dump a schema | 2 | Full schema output on an existing table |
| Explain a query | 1 | SQLite query plan for the same Active Record relation |
| Explicitly require every helper | 7 | Repeated requires and superclass identity |
| Resolve four helper constants on 16 threads | 7 | Concurrent first use and returned class names |

The PostgreSQL and abstract MySQL adapters also loaded against the patched abstract adapter and resolved both expected superclasses. SQL execution and schema operations in this comparison used SQLite.

## How large was the isolated saving?

We alternated stock-first and candidate-first order across 12 pairs of fresh macOS arm64 processes running CRuby 4.0.10, Active Record 8.1.4.1 and the sqlite3 gem 2.10.0. After the query probe each process ran a full GC and waited on stdin. The observing parent sampled the child's RSS with `ps -o rss= -p PID`. Stock median RSS was **53.42 MiB**, candidate median **52.91 MiB**. The median of the paired differences was **0.55 MiB**, with savings in **10/12 pairs**. Individual paired savings ranged from **−0.27 to +0.73 MiB**. These measurements cover a single database client, before the DDL or EXPLAIN paths run. [Full Rails workload and worker measurements](rails-worker-replacement.md)

To reproduce the behavior checks, use a checkout with Active Record 8.1.4.1 and sqlite3 available locally. Apply the patch to a disposable copy. The two invocations below select the stock and patched libraries. Compare their `checks` and `digest` fields for each mode, and inspect `helpers_after_crud` and `helpers_after_use`.

```sh
study="$PWD"
candidate="$(mktemp -d)"
cp -R "$(bundle show activerecord)" "$candidate/activerecord"
(cd "$candidate" && git apply --check "$study/script/rails_feature_loading/active-record-ddl-8.1.4.1.patch" &&
  git apply "$study/script/rails_feature_loading/active-record-ddl-8.1.4.1.patch")
for mode in query ddl dump explain explicit threads; do
  bundle exec ruby script/rails_feature_loading/check.rb "$mode"
  bundle exec ruby -I"$candidate/activerecord/lib" script/rails_feature_loading/check.rb "$mode"
done
```

## Would sharing Active Support's delegate code save more?

Active Support compiles forwarding methods where each `delegate` is declared. We followed the surviving objects allocated at its `module_eval` call through the same stock boot trace and four separate first-request worker traces. At boot, **954 CRuby instruction sequences occupied 1,060,356 bytes**. Of these, 487 had a direct method-entry reference. Declaration files attributed 266 to Active Record, 86 to Action Pack and 38 to Action View. A method can have additional instruction sequences, including rescue handlers. [Active Support generator](https://github.com/rails/rails/blob/v8.1.4.1/activesupport/lib/active_support/delegation.rb#L146) · [Worker trace procedure](worker-memory-ownership.md#repeat-the-traces)

Each worker retained **335 newly generated instruction sequences (374,432 bytes)** through its first 32 requests. Of 169 directly referenced by method entries, 146 came from Active Record declaration files. Counting *all* traced objects at that source line gave **1,131,676 bytes at boot** and **397,232 new bytes per worker**. Together the two windows suggest at most **1.46 MiB of directly attributed shallow object size** to target, even if a replacement eliminated every counted object. Actual savings depend on the replacement's storage, page sharing and allocator behavior. To repeat the count on private JSONL heaps from these windows, run `python3 script/rails_feature_loading/delegation_heap.py HEAP...`. The script publishes only counts, sizes and framework groups. [Aggregate reader](../../script/rails_feature_loading/delegation_heap.py)

A Ruby probe installed one shared forwarding body with `define_method` and marked it private. The receiving class still owned the method, but its source location moved from the declaration to the shared body. An exact required argument and block became generic positional, keyword and block forwarding. A compatible replacement would also need to evaluate the target once, preserve writer arity, distinguish a missing method on a nil target from a failure inside the target, and honor methods that nil itself implements. A whole-generator native rewrite has a small measured opportunity relative to this compatibility work. An individual dependency that can stay unloaded across a full worker lifetime remains the more promising target. [Ruby Module#define_method](https://docs.ruby-lang.org/en/4.0/Module.html#method-i-define_method) · [Earlier Spinel experiment](spinel-template-path.md)
