"""Count retained CRuby objects allocated by Active Support 8.1.4.1's delegate generator."""
import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import re

FRAMEWORK_GEMS = {
    "actioncable", "actionmailbox", "actionmailer", "actionpack", "actiontext",
    "actionview", "activejob", "activemodel", "activerecord", "activestorage",
    "activesupport", "railties",
}


def objects(path):
    with path.open() as stream:
        for line in stream:
            yield json.loads(line)


def framework(source):
    match = re.search(r"/gems/([^/]+)-\d[^/]*/", source)
    return match[1] if match and match[1] in FRAMEWORK_GEMS else "other"


def summarize(path):
    count = size = iseq_bytes = 0
    iseqs = set()
    for row in objects(path):
        source = row.get("file", "")
        if row.get("line") != 146 or not source.endswith("/active_support/delegation.rb"):
            continue
        count += 1
        size += row["memsize"]
        if row.get("imemo_type") == "iseq":
            iseqs.add(row["address"])
            iseq_bytes += row["memsize"]

    declarations = defaultdict(set)
    for row in objects(path):
        if row.get("imemo_type") == "ment":
            for address in iseqs.intersection(row.get("references", ())):
                declarations[address].add(framework(row.get("file", "")))
    by_framework = Counter(
        next(iter(groups)) if len(groups) == 1 else "multiple" for groups in declarations.values()
    )
    return {
        "traced_objects": count,
        "shallow_bytes": size,
        "iseqs": len(iseqs),
        "iseq_bytes": iseq_bytes,
        "iseqs_with_method_entries": len(declarations),
        "by_declaration_framework": dict(by_framework.most_common()),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("heaps", type=Path, nargs="+")
    print(json.dumps([summarize(path) for path in parser.parse_args().heaps], indent=2))
