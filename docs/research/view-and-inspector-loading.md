# What can two isolated Rails autoloads save?

Deferring Action View's date selector saved **90.70 KiB** of measured Ruby object storage before first use. Deferring Action Dispatch's route inspector saved **104.08 KiB**. Both experiments produced matching output on stock and patched Rails. Their RSS differences varied in both directions. Neither result supports a production change for the 100 MB goal. [Larger Rails parser experiment](on-demand-lexers-and-parsers.md)

| Independent change | Live slots saved before use | Shallow bytes saved before use | Paired RSS saving before use, median (range) | Shallow bytes saved after use |
| --- | ---: | ---: | ---: | ---: |
| Load `DateTimeSelector` on the first date or time select | 269 | 92,877 | 168 KiB (−336 to +592 KiB) | 2,881 |
| Load route inspection and formatting on first use | 347 | 106,573 | 40 KiB (−976 to +528 KiB) | −680 |

Each entry is the median of ten paired differences, calculated as stock minus candidate. A negative value means the candidate used more memory. Each of the 40 processes ran CRuby 4.0.10 on macOS arm64 with Rails 8.1.4.1. Both sides loaded the same Rails components from matching overlay directories. We alternated launch order in successive pairs. At each checkpoint the probe ran a full GC, read live slots and `ObjectSpace.count_objects_size[:TOTAL]`, then sampled RSS with `ps`. ObjectSpace includes sizes reported for VM-internal objects. RSS also includes shared pages and memory the allocator still holds. These are isolated component measurements on one machine. [Ruby ObjectSpace accounting](https://docs.ruby-lang.org/en/4.0/ObjectSpace.html#method-c-count_objects_size) · [Measurement and behavior checks](../../script/rails_view_loading/check.rb)

## What did the two changes defer?

**Action View** defines `DateTimeSelector` in the same file as the public date helpers. We moved its original class body into a separate file and registered a Ruby autoload at its original namespace. Requiring the helpers then left the selector unloaded. The first call to `select_year` loaded it. Year, month, day, 12-hour clock, minute-step and second selections produced the same HTML as stock, and the ordering constants matched. Extracting the class changes its source filename for backtraces and reflection. [Rails date helper](https://github.com/rails/rails/blob/v8.1.4.1/actionview/lib/action_view/helpers/date_helper.rb)

**Action Dispatch** requires four routing inspection and formatting constants when its debug middleware loads. We registered autoloads for those constants, all pointing to the existing inspector file. A successful Rack response passed through the middleware with the inspector still unloaded. Listing a real named route then loaded the original inspector. The compact and expanded listings, route name and HTML formatter class matched stock. [Rails debug middleware](https://github.com/rails/rails/blob/v8.1.4.1/actionpack/lib/action_dispatch/middleware/debug_exceptions.rb) · [Routing inspector and formatters](https://github.com/rails/rails/blob/v8.1.4.1/actionpack/lib/action_dispatch/routing/inspector.rb)

## Reproduce on a workstation

The builder checks the SHA-256 of each original file before writing to an empty directory. From this repository with Rails 8.1.4.1 installed, create matching stock and patched overlays. These commands leave the installed gems intact. [Overlay builder](../../script/rails_view_loading/build.rb)

```sh
study=tmp/rails-components
av=$(ruby -e 'print Gem::Specification.find_by_name("actionview","8.1.4.1").full_gem_path')
ap=$(ruby -e 'print Gem::Specification.find_by_name("actionpack","8.1.4.1").full_gem_path')
date_file=lib/action_view/helpers/date_helper.rb
debug_file=lib/action_dispatch/middleware/debug_exceptions.rb

mkdir -p "$study/stock-date/$(dirname "$date_file")" "$study/stock-inspector/$(dirname "$debug_file")"
cp "$av/$date_file" "$study/stock-date/$date_file"
cp "$ap/$debug_file" "$study/stock-inspector/$debug_file"
ruby script/rails_view_loading/build.rb date "$av" "$study/patch-date"
ruby script/rails_view_loading/build.rb inspector "$ap" "$study/patch-inspector"

for i in 1 2 3 4 5 6 7 8 9 10; do
  for feature in date inspector; do
    set -- stock patch
    if [ "$((i % 2))" -eq 0 ]; then set -- patch stock; fi
    for arm in "$@"; do
      ruby -I "$study/$arm-$feature/lib" script/rails_view_loading/check.rb "$feature" \
        > "$study/$feature-$i-$arm.json"
    done
  done
done
```

For each pair, compare `checks` and `digest`. `deferred_at_boot` should be true only on the patched side. Subtract the patched `before` and `after` values from their stock counterparts within each pair, then take the median across pairs. The probe needs a `ps` implementation supporting RSS in KiB.
