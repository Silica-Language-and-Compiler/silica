#!/usr/bin/env python3
"""Splits Silica's bill of materials and cryptography bill of materials by platform.

    python3 -I tools/split_bom.py --check [<folder>]
    python3 -I tools/split_bom.py --out <dir> <silica.bom> <cbom.cdx.json>

Every component of contract/cbom.cdx.json carries a property silica:platforms, and every entry
under [dependencies] in silica.bom starts with its platforms in brackets. The value is "all", or
"tooling" (build and test only, in no program), or targets of [silica].targets separated by commas.

--check   fails, printing every problem, when a component or a dependency entry has no platforms
          or names something that is not a target, or when a component that applies to a target
          refers (algorithmRef and the like) to one that does not, so that the target's CBOM would
          hold a reference to nothing. The release workflow and bom.yml run it.
--out     writes, for each target T, silica-T.bom (targets = ["T"], and only the dependency
          entries for T) and cbom-T.cdx.json (only the components for T, with a serial number of
          its own, derived from the full CBOM's so that a rerun writes the same one). It reads the
          files it is given, so run it on the copies with the release version stamped in. The full
          silica.bom and cbom.cdx.json stay the ones `silica install` reads.

Python 3, standard library only.
"""
import copy
import json
import os
import re
import sys
import uuid

PROPERTY = "silica:platforms"
ENTRY = re.compile(r"#   \[([^\]]*)\] ")
CONTINUATION = re.compile(r"#     ")

problems = []


def targets_of(bom):
    for line in bom.splitlines():
        m = re.match(r'\s*targets\s*=\s*\[(.*)\]', line)
        if m:
            return re.findall(r'"([^"]*)"', m.group(1))
    sys.exit("split_bom: silica.bom has no [silica] targets line")


def parse_platforms(value, targets, where):
    """The set of targets value names, or None for tooling; a problem when it is not valid."""
    items = [v.strip() for v in (value or "").split(",") if v.strip()]
    if items == ["all"]:
        return set(targets)
    if items == ["tooling"]:
        return None
    unknown = [v for v in items if v not in targets]
    if not items or unknown:
        problems.append(f"{where}: platforms {value!r} must be all, tooling, or targets from silica.bom "
                        f"({', '.join(targets)})")
        return set()
    return set(items)


def component_platforms(component, targets):
    values = [p.get("value") for p in component.get("properties") or []
              if isinstance(p, dict) and p.get("name") == PROPERTY]
    where = f"cbom.cdx.json: {component.get('bom-ref')!r}"
    if len(values) != 1:
        problems.append(f"{where} needs exactly one {PROPERTY} property")
        return set()
    return parse_platforms(values[0], targets, where)


def references(node):
    if isinstance(node, dict):
        for key, value in node.items():
            if key.endswith("Ref") and key != "bom-ref":
                yield from value if isinstance(value, list) else [value]
            else:
                yield from references(value)
    elif isinstance(node, list):
        for value in node:
            yield from references(value)


def dependency_sections(bom):
    """silica.bom's lines, each with the platforms of the dependency entry it belongs to (None
    outside an entry), and the problems found in entries."""
    section, current, out = None, None, []
    for number, line in enumerate(bom.splitlines(keepends=True), 1):
        header = re.match(r"\s*\[([^\]]*)\]\s*(#.*)?$", line)
        if header and not line.lstrip().startswith("#"):
            section, current = header.group(1).strip(), None
            out.append((line, None))
            continue
        if section == "dependencies":
            entry = ENTRY.match(line)
            if entry:
                current = (entry.group(1), number)
            elif not CONTINUATION.match(line):
                current = None
        out.append((line, current))
    return out


def load(bom_path, cbom_path):
    with open(bom_path, encoding="utf-8") as f:
        bom = f.read()
    with open(cbom_path, encoding="utf-8") as f:
        cbom = json.load(f)
    return bom, cbom


def check(bom, cbom):
    targets = targets_of(bom)
    components = cbom.get("components") or []
    if any(c.get("components") for c in components):
        problems.append("cbom.cdx.json: nested components are not split; keep the list flat")
    applies = {c.get("bom-ref"): component_platforms(c, targets) for c in components}
    for c in components:
        own = applies.get(c.get("bom-ref"))
        for ref in references(c):
            theirs = applies.get(ref)
            if own is None or ref not in applies:
                continue
            missing = sorted(own - (theirs or set()))
            if missing:
                problems.append(f"cbom.cdx.json: {c.get('bom-ref')!r} refers to {ref!r}, which does not "
                                f"apply to {', '.join(missing)}")
    seen = set()
    for line, entry in dependency_sections(bom):
        if entry and entry not in seen:
            seen.add(entry)
            parse_platforms(entry[0], targets, f"silica.bom line {entry[1]}")
    return targets, applies


def split(bom, cbom, out):
    targets, applies = check(bom, cbom)
    if problems:
        return
    os.makedirs(out, exist_ok=True)
    base = cbom.get("serialNumber", "")
    lines = dependency_sections(bom)
    for target in targets:
        part = copy.deepcopy(cbom)
        keep = [c for c in part.get("components") or [] if target in (applies[c.get("bom-ref")] or set())]
        kept = {c["bom-ref"] for c in keep}
        part["components"] = keep
        part["serialNumber"] = "urn:uuid:" + str(uuid.uuid5(uuid.NAMESPACE_URL, f"{base}/{target}"))
        meta = part.setdefault("metadata", {})
        subject = meta.setdefault("component", {})
        subject["description"] = (subject.get("description", "") +
                                  f" This copy holds only what applies to {target}.").strip()
        meta.setdefault("properties", []).extend([
            {"name": "silica:platform", "value": target},
            {"name": "silica:full-cbom", "value": "cbom.cdx.json"}])
        for dependency in part.get("dependencies") or []:
            dependency["dependsOn"] = [r for r in dependency.get("dependsOn") or [] if r in kept]
        with open(os.path.join(out, f"cbom-{target}.cdx.json"), "w", encoding="utf-8") as f:
            json.dump(part, f, indent=2, ensure_ascii=False)
            f.write("\n")

        text = []
        for line, entry in lines:
            if entry is not None:
                named = parse_platforms(entry[0], targets, "silica.bom")
                if named is None or target not in named:
                    continue
            if re.match(r"\s*targets\s*=", line):
                line = re.sub(r"\[.*\]", f'["{target}"]', line, count=1)
            text.append(line)
        if text and text[0].startswith("#"):
            text.insert(1, f"#\n# This copy is for {target} only: [silica].targets names it alone, [dependencies]\n"
                           f"# keeps the entries for it, and its CBOM is cbom-{target}.cdx.json.\n")
        with open(os.path.join(out, f"silica-{target}.bom"), "w", encoding="utf-8") as f:
            f.write("".join(text))
        print(f"split_bom: {target}: {len(keep)} of {len(applies)} CBOM components")


def main():
    args = sys.argv[1:]
    if args[:1] == ["--check"] and len(args) <= 2:
        root = args[1] if len(args) == 2 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        bom, cbom = load(os.path.join(root, "silica.bom"), os.path.join(root, "contract/cbom.cdx.json"))
        targets, applies = check(bom, cbom)
        if not problems:
            print(f"split_bom: every component and dependency names its platforms ({len(applies)} components, "
                  f"{len(targets)} targets)")
    elif args[:1] == ["--out"] and len(args) == 4:
        bom, cbom = load(args[2], args[3])
        split(bom, cbom, args[1])
    else:
        sys.exit(__doc__.split("\n\n")[1])
    for text in problems:
        print(f"split_bom: {text}", file=sys.stderr)
    if problems:
        sys.exit(1)


if __name__ == "__main__":
    main()
