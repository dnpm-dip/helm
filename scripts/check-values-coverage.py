#!/usr/bin/env python3
"""Fail when a template references a .Values path that values.yaml does not
declare. A strict generated schema (additionalProperties: false) silently
disables any feature whose key is missing from values.yaml: this audit is the
guard Authelia's chart lacked when its HPA metrics became dead code.

A reference resolves when every dot segment walks through the parsed values
tree; a path that lands in a free-form map (an empty {} or any non-mapping
leaf) is considered covered by that map.

What this does NOT catch, part one: a value read through a VARIABLE rather
than a literal dotted chain. The regex below only matches ".Values.foo.bar"
spelled out in the template text, so a shared helper that takes a values
subtree as an argument and reads "$route.matches" or "$ing.tls" off it is
invisible here - the audit sees the caller's ".Values.backend.route" and
stops there. That blind spot let _ingress.tpl read `$route.matches` and
`$route.filters` for several commits while values.yaml declared neither, so
the strict schema rejected every attempt to set them and the backend's
HTTPRoute silently defaulted to a catch-all. When a helper destructures a
values subtree, check by hand that every field it reads is declared.

What this does NOT catch, part two: the opposite direction. A key declared in
values.yaml but never read by any template (no literal ".Values.foo.bar"
chain naming it anywhere under templates/**/*) is invisible to this audit -
it only walks from templates to values.yaml, never the reverse. Such a dead
value passes both this check and the generated JSON schema (which is
compiled from values.yaml itself, so it happily documents and validates a
key nothing reads). This exact blind spot let a dead
`portal.internalAuthupUrl` value through for part of this chart's initial
build, before the task that wired it into _portal-env.tpl landed; catching
a values.yaml key with zero template references needs a separate,
values.yaml-to-templates pass, which this script does not perform.
"""
import re
import sys
from pathlib import Path

chart = Path(sys.argv[1] if len(sys.argv) > 1 else "charts/dnpm-dip")
raw = (chart / "values.yaml").read_text()

try:
    import yaml
    values = yaml.safe_load(raw) or {}
    deep = True
except ImportError:
    # Degraded mode without PyYAML (CI runners ship it): top-level keys only.
    print("WARNING: PyYAML unavailable, checking top-level keys only", file=sys.stderr)
    values = {m.group(1): {} for m in re.finditer(r"^([a-zA-Z0-9_]+):", raw, re.M)}
    deep = False

refs = set()
pattern = re.compile(r"\.Values\.([a-zA-Z0-9_]+(?:\.[a-zA-Z0-9_]+)*)")
for tpl in chart.glob("templates/**/*"):
    if tpl.is_file():
        refs.update(pattern.findall(tpl.read_text()))

failures = []
for ref in sorted(refs):
    node = values
    for segment in ref.split("."):
        if isinstance(node, dict):
            if segment in node:
                node = node[segment]
            elif len(node) == 0 and (deep or node is not values):
                break  # free-form map covers its children
            else:
                failures.append(ref)
                break
        else:
            break  # non-mapping leaf covers deeper access (lists, scalars)

if failures:
    for ref in failures:
        print(f"MISSING values key referenced by templates: {ref}")
    sys.exit(1)
print(f"values coverage OK ({len(refs)} referenced paths)")
