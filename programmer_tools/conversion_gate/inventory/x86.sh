#!/bin/bash
# linux_x86_64 vs ESP32-S3_raw (plan A.3 last paragraph). usage: x86.sh <extracted emitter dir>
cd "$1"
unit() { find "$1" -name '*.silica' -not -path '*/board/*' -not -path '*/ladder/*' | sed "s|^$1/||" | sort; }
i0=0;d0=0;l0=0;i1=0;d1=0;l1=0
for f in $(unit linux_x86_64); do
  [ -f ESP32-S3_raw/$f ] || continue
  if cmp -s linux_x86_64/$f ESP32-S3_raw/$f; then i0=$((i0+1)); else d0=$((d0+1)); l0=$((l0+$(diff linux_x86_64/$f ESP32-S3_raw/$f | grep -c '^[<>]'))); fi
  sed -E 's/(x86|arm)_/xt_/g' linux_x86_64/$f | grep -vE '^[[:space:]]*//' > /tmp/x86a.$$; grep -vE '^[[:space:]]*//' ESP32-S3_raw/$f > /tmp/x86b.$$
  if cmp -s /tmp/x86a.$$ /tmp/x86b.$$; then i1=$((i1+1)); else d1=$((d1+1)); l1=$((l1+$(diff /tmp/x86a.$$ /tmp/x86b.$$ | grep -c '^[<>]'))); fi
done
echo "raw: identical $i0 differ $d0 lines $l0 | normalised: identical $i1 differ $d1 lines $l1"; rm -f /tmp/x86a.$$ /tmp/x86b.$$
