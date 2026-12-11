#!/usr/bin/env python3
"""Checks this extension's cryptography bill of materials (CBOM), contract/cbom.cdx.json.

    python3 -I tools/check_cbom.py            # check the extension this file is in
    python3 -I tools/check_cbom.py <folder>   # check another extension

It prints every problem it finds and exits 1 when there is one. It fails when:

  1. cbom.cdx.json is not JSON, not CycloneDX 1.6, or has no valid serial number
  2. metadata.component.name is not [package].name in silica.bom
  3. metadata.component.version is not "unreleased", which tools/package.sh replaces
  4. a bom-ref is missing or appears twice, or a reference names one that does not exist
  5. an evidence location does not exist, or its symbol is no longer in that file
  6. a component's name does not appear in cryptography.md
  7. the source uses a known crypto library or system random generator, and no component gives
     that file as evidence

Check 7 cannot recognise hand-written cryptography. Review has to catch that.

Python 3, standard library only. The same file is in every extension; keep the copies identical.
"""
import json
import os
import re
import sys

CBOM = "contract/cbom.cdx.json"
READABLE = "contract/cryptography.md"

SERIAL = re.compile(r"urn:uuid:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\Z", re.IGNORECASE)

# Comments, and the string and character literals that may hold what looks like one.
LEXEMES = re.compile(
    r'//[^\n]*|/\*.*?(?:\*/|\Z)|"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'', re.DOTALL)

# What check 7 looks for: (pattern, what it finds). The first group, if any, names it.
CRYPTO_USES = [
    (re.compile(r'^\s*#\s*(?:include|import)\s*[<"]((?:openssl|mbedtls|CommonCrypto|Security)/'
                r'|sodium|psa/crypto)', re.MULTILINE), "includes"),
    (re.compile(r"\b(getrandom|getentropy|arc4random\w*|CCRandomGenerateBytes)\s*\("), "calls"),
    (re.compile(r"(/dev/urandom)\b"), "reads"),
    (re.compile(r'^\s*link_library:\s*"(ssl|crypto|sodium|mbedcrypto)"', re.MULTILINE), "links"),
]

problems = []


def problem(text):
    problems.append(text)


def read(root, path):
    with open(os.path.join(root, path), encoding="utf-8", errors="replace") as f:
        return f.read()


def bom_string(text, section, key):
    """A "string" value of silica.bom, or None."""
    current = None
    for line in text.splitlines():
        header = re.match(r"\s*\[([^\]]*)\]", line)
        if header:
            current = header.group(1).strip()
        elif current == section:
            value = re.match(r'\s*%s\s*=\s*"([^"]*)"' % re.escape(key), line)
            if value:
                return value.group(1)
    return None


def as_dict(value):
    return value if isinstance(value, dict) else {}


def dicts(value):
    """The objects in a JSON list; nothing when it is not a list."""
    return [v for v in value if isinstance(v, dict)] if isinstance(value, list) else []


def references(node):
    """Every (key, value) under node that refers to a bom-ref, such as algorithmRef."""
    if isinstance(node, dict):
        for key, value in node.items():
            if key.endswith("Ref") and key != "bom-ref":
                for ref in value if isinstance(value, list) else [value]:
                    yield key, ref
            else:
                yield from references(value)
    elif isinstance(node, list):
        for value in node:
            yield from references(value)


def components_in(cbom):
    """The components, with the ones nested in others."""
    found = []
    waiting = dicts(cbom.get("components"))
    while waiting:
        component = waiting.pop(0)
        found.append(component)
        waiting = dicts(component.get("components")) + waiting
    return found


def occurrences(component):
    return dicts(as_dict(component.get("evidence")).get("occurrences"))


def check_format(cbom):
    if cbom.get("bomFormat") != "CycloneDX" or cbom.get("specVersion") != "1.6":
        problem(f'{CBOM} is not CycloneDX 1.6 (it needs "bomFormat": "CycloneDX" and "specVersion": "1.6")')
    serial = cbom.get("serialNumber")
    if not isinstance(serial, str) or not SERIAL.match(serial):
        problem(f"{CBOM}: serialNumber must be urn:uuid: and a UUID (got {serial!r})")


def check_subject(cbom, bom):
    subject = as_dict(as_dict(cbom.get("metadata")).get("component"))
    package = bom_string(bom, "package", "name")
    if subject.get("name") != package:
        problem(f"{CBOM}: metadata.component.name is {subject.get('name')!r}, "
                f"but silica.bom names the package {package!r}")
    if subject.get("version") != "unreleased":
        problem(f"{CBOM}: metadata.component.version must be \"unreleased\", "
                f"which packaging replaces (got {subject.get('version')!r})")


def check_references(cbom, components):
    subject = as_dict(as_dict(cbom.get("metadata")).get("component"))
    refs = set()
    for component in [subject] + components:
        ref = component.get("bom-ref")
        if not isinstance(ref, str) or not ref:
            problem(f"{CBOM}: component {component.get('name')!r} has no bom-ref")
        elif ref in refs:
            problem(f"{CBOM}: bom-ref {ref!r} appears twice")
        else:
            refs.add(ref)
    used = list(references(cbom.get("components")))
    for dependency in dicts(cbom.get("dependencies")):
        used.append(("dependency", dependency.get("ref")))
        for key in ("dependsOn", "provides"):
            used += [(key, ref) for ref in dependency.get(key) or []]
    for key, ref in used:
        if not isinstance(ref, str) or ref not in refs:
            problem(f"{CBOM}: {key} names {ref!r}, which no component has as its bom-ref")


def check_evidence(root, components):
    for component in components:
        name = component.get("name")
        for occurrence in occurrences(component):
            location, symbol = occurrence.get("location"), occurrence.get("symbol")
            if not isinstance(location, str) or os.path.isabs(location) or ".." in location.split("/") \
                    or not os.path.isfile(os.path.join(root, location)):
                problem(f"{CBOM}: {name}: evidence location {location!r} is not a file here")
            elif not isinstance(symbol, str) or not symbol:
                problem(f"{CBOM}: {name}: the evidence in {location} has no symbol (text to find in it)")
            elif symbol not in read(root, location):
                problem(f"{CBOM}: {name}: {symbol!r} is no longer in {location}")


def check_readable(root, components):
    if not os.path.isfile(os.path.join(root, READABLE)):
        problem(f"{READABLE} does not exist")
        return
    text = read(root, READABLE)
    for component in components:
        name = component.get("name")
        if not isinstance(name, str) or not name:
            problem(f"{CBOM}: component {component.get('bom-ref')!r} has no name")
        elif not re.search(r"(?<!\w)%s(?!\w)" % re.escape(name), text):
            problem(f"{READABLE} does not mention {name}, which {CBOM} lists")


def without_comments(text):
    return LEXEMES.sub(lambda m: " " if m.group().startswith("/") else m.group(), text)


def check_source(root, source, components):
    evidence = {os.path.normpath(o["location"]) for c in components for o in occurrences(c)
                if isinstance(o.get("location"), str)}
    for folder, subfolders, files in os.walk(os.path.join(root, source)):
        subfolders[:] = sorted(s for s in subfolders if s != ".silica-build")
        for name in sorted(files):
            path = os.path.relpath(os.path.join(folder, name), root)
            if os.path.normpath(path) in evidence:
                continue
            text = without_comments(read(root, path))
            for pattern, verb in CRYPTO_USES:
                for found in sorted({m.group(1) for m in pattern.finditer(text)}):
                    problem(f"{path} {verb} {found}, but no component in {CBOM} gives that file as evidence")


def main():
    if len(sys.argv) > 2:
        sys.exit("usage: check_cbom.py [<folder>]")
    here = os.path.dirname(os.path.abspath(__file__))
    root = sys.argv[1] if len(sys.argv) == 2 else os.path.dirname(here)
    try:
        bom = read(root, "silica.bom")
        cbom = json.loads(read(root, CBOM))
    except (OSError, ValueError) as error:
        sys.exit(f"check_cbom: {CBOM}: {error}")
    if not isinstance(cbom, dict):
        sys.exit(f"check_cbom: {CBOM} is not a JSON object")

    components = components_in(cbom)
    check_format(cbom)
    check_subject(cbom, bom)
    check_references(cbom, components)
    check_evidence(root, components)
    check_readable(root, components)
    check_source(root, bom_string(bom, "modules", "source") or "src", components)

    for text in problems:
        print(f"check_cbom: {text}", file=sys.stderr)
    if problems:
        sys.exit(1)
    print(f"check_cbom: {CBOM} is consistent ({len(components)} components)")


if __name__ == "__main__":
    main()
