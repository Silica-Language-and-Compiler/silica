#!/bin/sh
# Runs the claim_free benchmark for one target and prints its console output (builds first when
# build/<target>/ has no program).
#   ./run.sh [target]
# target: apple_silicon_mac | linux_aarch64 | linux_x86_64 (run on that host) | ESP32-S3_raw |
#         STM32-L476RG_raw (default).
# Boards: the image is loaded into RAM (nothing is written to flash) and run; the board must be
# attached with nothing else using it. BOARD_PORT chooses the serial port (ESP32-S3_raw default
# /dev/cu.usbserial-120), BOARD_PYTHON a Python with pyserial (and esptool for the ESP32-S3), BOARD_TIMEOUT
# the seconds to wait for the program to end (default 120). Exit status: the program's (hosted) or
# the driver's (boards).
. "$(dirname "$0")/lib.sh"
cd "$APP"
[ -f "$OUT" ] || "$APP/build.sh" "$TARGET" || exit $?
if [ "$KIND" = hosted ]; then
    exec "$OUT"
fi
exec "$BOARD_PYTHON" "$BOARD/tools/run_on_board.py" --timeout "${BOARD_TIMEOUT:-120}" "$IMAGE"
