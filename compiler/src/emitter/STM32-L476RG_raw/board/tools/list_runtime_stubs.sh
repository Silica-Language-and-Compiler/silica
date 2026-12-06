#!/bin/sh
# Checks the silica_rt_* entries (and the pid-registry init entries) that emitted code and the board runtime
# reference against what board/runtime/*.S really defines. Comments are ignored: Silica `//` and `{- -}`
# (a `//` inside an emitted-assembly string is an assembler comment and is ignored too), assembler `//` and
# `/* */` (the only styles the runtime .S files use). Names match as whole symbols.
# A `.weak` declaration with no definition counts as satisfied (the symbol is optional and resolves to 0); linker-script
# assignments count as definitions.
#   list_runtime_stubs.sh        report (a) referenced but not defined, (b) defined only as an "unsupported"
#                                abort stub; exit 0 when both are empty, 1 otherwise
# Category (b) looks for entries whose whole body is a branch to the board's not-ported abort routine
# (silica_rt_unsupported, once in rt_console.S). That routine and the stub file rt_stubs.S no longer exist, so (b) is
# empty by construction; the check stays armed and starts to work again as soon as a runtime file defines
# silica_rt_unsupported (a stub macro branching to it is found too). When the routine is not defined it is switched off
# (a branch to a name nothing defines already shows up in (a)).
#   list_runtime_stubs.sh -u     also report (c) defined but never referenced (informational, no effect on status)
# POSIX sh; runs under dash.
set -eu
unused=0
case "${1-}" in -u) unused=1 ;; '') ;; *) echo "usage: $0 [-u]" >&2; exit 2 ;; esac
here=$(cd "$(dirname "$0")" && pwd)
tree="$here/../.."
rt="$here/../runtime"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
unsupported=silica_rt_unsupported   # the board's not-ported abort entry (none today; see the head comment)

# Drops comments from the files named on the command line, one file at a time (comment state never crosses files).
strip() {
    for f in "$@"; do
        awk -v silica="$1" 'BEGIN { blk = 0 }
        { line = $0; out = ""; ins = 0; n = length(line); i = 1
          while (i <= n) {
            c = substr(line, i, 1); d = substr(line, i, 2)
            if (blk) { if (d == (sflag ? "-}" : "*/")) { blk = 0; i += 2 } else i++; continue }
            if (ins) {
                if (c == "\\") { out = out d; i += 2; continue }
                if (c == "\"") { ins = 0; out = out c; i++; continue }
                if (d == "//") { i = n + 1; continue }   # assembler comment inside emitted text: drop to line end
                out = out c; i++; continue
            }
            if (d == "//") break
            if (sflag && d == "{-") { blk = 1; i += 2; continue }
            if (!sflag && d == "/*") { blk = 1; i += 2; continue }
            if (c == "\"") ins = 1
            out = out c; i++
          }
          print out }' sflag="$SFLAG" "$f"
    done
}

# 1. Referenced names: whole words from emitter sources and runtime code (a trailing `_` is a name built by concat).
words() {
    tr -c 'A-Za-z0-9_.\n' ' ' | tr ' ' '\n' | sed 's/^_//' \
        | grep -E '^silica_(rt_[A-Za-z0-9_]*[A-Za-z0-9]|pid_registry_init|dangerous_pid_registry_init|device_pid_registry_init)$' || true
}
SFLAG=1; export SFLAG
find "$tree" -name '*.silica' | sort | while read -r f; do strip "$f"; done | words | sort -u > "$tmp/ref_silica"
SFLAG=0; export SFLAG
for f in "$rt"/*.S "$rt"/*.h; do [ -e "$f" ] && strip "$f"; done > "$tmp/rt.s"
# linker scripts: only the symbol a line assigns counts (the right-hand side may test a --defsym input, which the build tool supplies)
for f in "$rt"/*.ld; do strip "$f"; done | sed 's/^\([ \t]*[A-Za-z0-9_]*[ \t]*=\).*/\1/' >> "$tmp/rt.s"

# The abort routine is only looked for when the runtime defines it; without it no branch can be a stub branch.
if ! grep -Eq "(^|[^A-Za-z0-9_])$unsupported[ 	]*:|^[ 	]*(FUNC|LFUNC)[ 	]+$unsupported([^A-Za-z0-9_]|$)" "$tmp/rt.s"; then
    unsupported=NO_SUCH_ABORT_ROUTINE
fi

# 2. Macros that define their first argument as a symbol (a label `\arg:` or a call of another such macro or FUNC/LFUNC),
#    and the ones that only branch to the unsupported abort.
awk -v unsup="$unsupported" '
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
/^[ \t]*\.macro[ \t]/ { m = $2; sub(/,.*/, "", m); a = $3; sub(/,.*/, "", a); inm = 1; mac[m] = 1; arg[m] = a; body[m] = ""; ninst[m] = 0; next }
/^[ \t]*\.endm/ { inm = 0; next }
inm { body[m] = body[m] "\n" $0; t = trim($0)
      if (t !~ /^\./ && t !~ /^[A-Za-z0-9_]*:/ && t !~ /^(FUNC|LFUNC)[ \t]/) { ninst[m]++; if (t ~ ("^bl?(\\.w)?[ \t]+" unsup "$")) stubbr[m] = 1 } next }
END { def["FUNC"] = 1; def["LFUNC"] = 1
      for (pass = 0; pass < 6; pass++) for (m in mac) { if (m in def) continue
        n = split(body[m], ls, "\n")
        for (k = 1; k <= n; k++) { t = trim(ls[k])
          if (t == "\\" arg[m] ":") def[m] = 1
          else { split(t, w, /[ \t]+/); if ((w[1] in def) && w[2] == "\\" arg[m]) def[m] = 1 } } }
      for (m in def) if (m != "FUNC" && m != "LFUNC") print "D " m
      for (m in mac) if ((m in def) && stubbr[m] && ninst[m] == 1) print "S " m }' "$tmp/rt.s" > "$tmp/macros"
sed -n 's/^D //p' "$tmp/macros" > "$tmp/definers"
sed -n 's/^S //p' "$tmp/macros" > "$tmp/stubmacros"

# 3. Defined names (labels, definer macro invocations, .set/.equ) and defined-only-as-stub names; names defined by
#    an invocation are definitions, not references. Macro bodies are skipped (their \name is not a symbol).
awk -v unsup="$unsupported" -v dfile="$tmp/definers" -v sfile="$tmp/stubmacros" '
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function flush() { if (cur != "" && ni == 1 && first) print "S " cur; cur = ""; ni = 0; first = 0 }
BEGIN { while ((getline l < dfile) > 0) def[l] = 1; while ((getline l < sfile) > 0) stubm[l] = 1; def["FUNC"] = 1; def["LFUNC"] = 1 }
/^[ \t]*\.macro[ \t]/ { inm = 1; next }
/^[ \t]*\.endm/ { inm = 0; next }
inm { next }
{ t = trim($0); if (t == "") next
  if (t ~ /^[A-Za-z_.$][A-Za-z0-9_.$]*:/) { name = t; sub(/:.*/, "", name); flush(); cur = name; print "D " name; t = trim(substr(t, length(name) + 2)); if (t == "") next }
  split(t, w, /[ \t,]+/)
  if (w[2] == "=" && w[1] ~ /^_?silica_/) { print "D " w[1]; next }   # linker-script symbol
  if (w[1] == ".weak") { print "W " w[2]; next }   # weak declaration: an optional symbol, resolves to 0 when no one defines it
  if (w[1] ~ /^\.(set|equ)$/) { print "D " w[2]; next }
  if (w[1] in def) { flush(); cur = w[2]; print "D " w[2]; print "X " w[2]; if (w[1] in stubm) { print "S " w[2] } cur = ""; next }
  if (w[1] ~ /^\./) next
  if (w[1] ~ /^[0-9]+:$/) next
  ni++; if (ni == 1 && w[2] == unsup && w[1] ~ /^bl?(\.w)?$/) first = 1 }
END { flush() }' "$tmp/rt.s" > "$tmp/defs"
sed -n 's/^[DW] //p' "$tmp/defs" | sed 's/^_//' | sort -u > "$tmp/defined"
sed -n 's/^S //p' "$tmp/defs" | sort -u > "$tmp/stubs"
sed -n 's/^X //p' "$tmp/defs" | sort -u > "$tmp/invdefs"

# 4. Referenced from the runtime code itself: every whole word of the code, less the names an invocation defines
#    (a definition's own label does not count as a reference either).
words < "$tmp/rt.s" | sort > "$tmp/rt_words"
sed -n 's/^D //p' "$tmp/defs" | sort > "$tmp/deflines"   # (.weak declarations are not definitions of their own)
# a word occurring only as its own definition is not a reference: count occurrences, drop one per definition line
sort "$tmp/rt_words" | uniq -c | awk '{print $2, $1}' | sort > "$tmp/rt_count"
sed 's/^_//' "$tmp/deflines" | sort | uniq -c | awk '{print $2, $1}' | sort > "$tmp/def_count"
join -a1 "$tmp/rt_count" "$tmp/def_count" | awk '{ d = (NF > 2 ? $3 : 0); if ($2 - d > 0) print $1 }' > "$tmp/ref_rt"
sort -u "$tmp/ref_silica" "$tmp/ref_rt" > "$tmp/referenced"

# 5. Report.
comm -23 "$tmp/referenced" "$tmp/defined" > "$tmp/a"
comm -12 "$tmp/stubs" "$tmp/defined" > "$tmp/b"
comm -23 "$tmp/defined" "$tmp/referenced" | grep -E '^silica_(rt_|pid_registry_init|dangerous_pid_registry_init|device_pid_registry_init)' > "$tmp/c" || true
status=0
echo "(a) referenced but not defined:"; sed 's/^/  /' "$tmp/a"
echo "(b) defined only as an unsupported-abort stub:"; sed 's/^/  /' "$tmp/b"
[ -s "$tmp/a" ] || [ -s "$tmp/b" ] && status=1
if [ "$unused" = 1 ]; then echo "(c) defined but never referenced:"; sed 's/^/  /' "$tmp/c"; fi
exit $status
