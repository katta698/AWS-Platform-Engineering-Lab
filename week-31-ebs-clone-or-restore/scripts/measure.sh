#!/usr/bin/env bash
# Time a cold read of the payload off one volume.
#
#   bash measure.sh /dev/nvme1n1 source
#   bash measure.sh /dev/nvme2n1 clone
#   bash measure.sh /dev/nvme3n1 restore
#
# Run on the instance through Session Manager, once per volume, in that order.
# The source goes first on purpose: it is the control. If the source reads at
# roughly the same speed as the clone and the restore, the instance is the
# bottleneck and the comparison means nothing -- the numbers would be about
# t3.large, not about EBS.
#
# Reads the raw device, not a mounted file, and drops the page cache first.
# A second read of a mounted file comes out of RAM and reports a number that
# has nothing to do with the volume underneath it.
set -euo pipefail

DEV="${1:?usage: measure.sh <device> <label>}"
LABEL="${2:?usage: measure.sh <device> <label>}"
GIB="${3:-20}"

sync
echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null

echo "== ${LABEL} (${DEV}), cold read of ${GIB} GiB =="
sudo dd if="${DEV}" of=/dev/null bs=1M count=$((GIB * 1024)) \
     iflag=direct status=progress 2>&1 | tail -1
