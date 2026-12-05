#!/bin/bash
# Re-measure the conversion inventory on a branch tip using git plumbing only (no checkout).
# usage: inventory.sh [branch]   default: clear-on-release. Run from inside any worktree of the repo.
set -u
BR=${1:-clear-on-release}
S=${INVENTORY_SCRATCH:-${TMPDIR:-/tmp}/conversion_inventory}
T=$S/tip_$BR
rm -rf "$T"; mkdir -p "$T"
git archive "$BR" compiler/src/emitter | tar -x -C "$T"      # reads the object database only
E=$T/compiler/src/emitter
cd "$E"
EM="apple_silicon_mac linux_aarch64 linux_x86_64 ESP32-S3_raw STM32-L476RG_raw"
unit() { find "$1" -name '*.silica' -not -path '*/board/*' -not -path '*/ladder/*' | sed "s|^$1/||" | sort; }
echo "== A.1 sizes (units / lines / all .silica / lines / runtime .S+.ld lines)"
for d in $EM; do
  u=$(find $d -name '*.silica' -not -path '*/board/*' -not -path '*/ladder/*')
  a=$(find $d -name '*.silica')
  rt=0; [ -d $d/board/runtime ] && rt=$(cat $d/board/runtime/*.S $d/board/runtime/*.ld 2>/dev/null | wc -l)
  echo "$d $(echo "$u" | wc -l) $(echo "$u" | xargs cat | wc -l) | $(echo "$a" | wc -l) $(echo "$a" | xargs cat | wc -l) | rt $rt"
done
pair() { # a b [normalise]
  a=$1; b=$2; norm=${3:-none}
  ident=0; differ=0; lines=0; onlya=0; onlyb=0
  for f in $(unit $a); do [ -f $b/$f ] || onlya=$((onlya+1)); done
  for f in $(unit $b); do [ -f $a/$f ] || onlyb=$((onlyb+1)); done
  for f in $(unit $a); do
    [ -f $b/$f ] || continue
    case $norm in
      none) cmp -s $a/$f $b/$f && { ident=$((ident+1)); continue; }; n=$(diff $a/$f $b/$f | grep -c '^[<>]');;
      rename) sed -E 's/arm_(isa|vr|mem|float|frame)/xt_\1/g' $a/$f > /tmp/inv_a.$$; cmp -s /tmp/inv_a.$$ $b/$f && { ident=$((ident+1)); continue; }; n=$(diff /tmp/inv_a.$$ $b/$f | grep -c '^[<>]');;
      rename_nocomment) sed -E 's/arm_(isa|vr|mem|float|frame)/xt_\1/g' $a/$f | grep -vE '^[[:space:]]*//' > /tmp/inv_a.$$; grep -vE '^[[:space:]]*//' $b/$f > /tmp/inv_b.$$; cmp -s /tmp/inv_a.$$ /tmp/inv_b.$$ && { ident=$((ident+1)); continue; }; n=$(diff /tmp/inv_a.$$ /tmp/inv_b.$$ | grep -c '^[<>]');;
    esac
    differ=$((differ+1)); lines=$((lines+n)); [ -n "${LIST:-}" ] && echo "   $n $f"
  done
  echo "$a vs $b [$norm]: identical $ident differ $differ changed-lines $lines only-first $onlya only-second $onlyb"
}
echo "== A.2 / A.3 pairs"
pair apple_silicon_mac linux_aarch64
pair STM32-L476RG_raw ESP32-S3_raw
pair STM32-L476RG_raw ESP32-S3_raw rename
pair STM32-L476RG_raw ESP32-S3_raw rename_nocomment
LIST=1 pair STM32-L476RG_raw ESP32-S3_raw rename_nocomment | sort -rn | head -30
pair linux_aarch64 linux_x86_64
pair apple_silicon_mac STM32-L476RG_raw
echo "== identical in all five emitters"
cnt=0; ln=0
for f in $(unit apple_silicon_mac); do
  ok=1; for d in linux_aarch64 linux_x86_64 ESP32-S3_raw STM32-L476RG_raw; do cmp -s apple_silicon_mac/$f $d/$f || { ok=0; break; }; done
  [ $ok = 1 ] && { cnt=$((cnt+1)); ln=$((ln+$(wc -l < apple_silicon_mac/$f))); }
done; echo "files $cnt lines $ln"
echo "== helper exports (STM arm_* vs ESP xt_*)"
for h in isa vr mem float frame; do
  a=$(grep -h '^export' STM32-L476RG_raw/shared/arm_$h.silica | sort | wc -l); b=$(grep -h '^export' ESP32-S3_raw/shared/xt_$h.silica | sort | wc -l)
  d=$(diff <(grep -h '^export' STM32-L476RG_raw/shared/arm_$h.silica | sort) <(grep -h '^export' ESP32-S3_raw/shared/xt_$h.silica | sort) | grep -c '^[<>]')
  echo "$h arm=$a xt=$b differing-export-lines=$d"
done
echo "helper lines: arm $(cat STM32-L476RG_raw/shared/arm_*.silica | wc -l) xt $(cat ESP32-S3_raw/shared/xt_*.silica | wc -l)"
echo "== STM32 files changed by $BR vs origin/main"
cd - >/dev/null
git diff origin/main...$BR --name-status -- compiler/src/emitter/STM32-L476RG_raw | sed 's#compiler/src/emitter/STM32-L476RG_raw/##' > $S/changed_$BR.txt
awk '{print $1}' $S/changed_$BR.txt | sort | uniq -c
git diff origin/main...$BR --shortstat -- compiler/src/emitter/STM32-L476RG_raw
echo "== per emitter: files changed by $BR"
for d in $EM; do echo "$d $(git diff origin/main...$BR --name-only -- compiler/src/emitter/$d | wc -l) files; $(git diff origin/main...$BR --shortstat -- compiler/src/emitter/$d)"; done
rm -f /tmp/inv_a.$$ /tmp/inv_b.$$
