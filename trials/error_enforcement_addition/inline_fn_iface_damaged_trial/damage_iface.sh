#!/bin/sh
# damage_iface.sh <file.iface>
# Breaks exactly one `inline_fn=` record of an interface file so that sir_inline@record_fn cannot parse it (E4051): the
# last byte of the record is removed, which leaves its last `<byte count>:<bytes>` field short of its count (or without
# its ':'). Every other line of the file is kept as it was.
# Fails loudly (exit 2, a message on stderr) when the file is missing, holds no `inline_fn=` line or more than one, or the
# line does not start `inline_fn=<digits>:` (the record format of sir_inline.silica), so a change of the interface
# format shows up as an error of this trial and never as a silent pass.
# POSIX sh and awk only; the result is written to a new file and moved over the old one (no sed -i).

fail() {
	echo "damage_iface.sh: $*" >&2
	exit 2
}

f=$1
[ -n "$f" ] || fail "usage: damage_iface.sh <file.iface>"
[ -f "$f" ] || fail "no interface file $f"

count=$(grep -c '^inline_fn=' "$f")
[ "$count" = 1 ] || fail "$f holds $count inline_fn= lines, expected exactly 1 (the interface format changed?)"

line=$(grep '^inline_fn=' "$f")
case "$line" in
	inline_fn=[0-9]*:*) ;;
	*) fail "the inline_fn= line of $f does not start with <digits>: after the key (the record format changed?)" ;;
esac
[ "${#line}" -ge 14 ] || fail "the inline_fn= line of $f is too short to be a record"

before=$(wc -c < "$f")
awk '/^inline_fn=/ { print substr($0, 1, length($0) - 1); next } { print }' "$f" > "$f.damaged" || fail "awk failed on $f"
mv "$f.damaged" "$f" || fail "cannot replace $f"
after=$(wc -c < "$f")
[ "$after" -eq $((before - 1)) ] || fail "$f changed by $((after - before)) bytes, expected -1"
[ "$(grep -c '^inline_fn=' "$f")" = 1 ] || fail "$f lost its inline_fn= line"
exit 0
