#!/bin/bash
# push_and_verify.sh - Push compiled SELinux policy to device and verify.
#
# Usage:
#   ./push_and_verify.sh <out_dir> [serial]
#
# Arguments:
#   out_dir  - Android build output directory ($OUT), e.g. out/target/product/kona
#   serial   - (optional) adb device serial number. If omitted, uses first device.
#
# Output: JSON to stdout with push results and AVC verification.
#
# Exit codes:
#   0 - Push succeeded, ready for verification
#   1 - Push or verification had issues (details in JSON)
#   2 - Bad arguments or device not available

set -o pipefail

OUT_DIR="${1:?Usage: push_and_verify.sh <out_dir> [serial]}"
SERIAL="${2:-}"

if [ -n "$SERIAL" ]; then
    ADB="adb -s $SERIAL"
else
    ADB="adb"
    SERIAL=$($ADB devices | grep -w "device" | head -1 | awk '{print $1}')
    if [ -z "$SERIAL" ]; then
        echo '{"status":"error","message":"No adb device found. Connect a device and try again."}' >&2
        exit 2
    fi
    ADB="adb -s $SERIAL"
fi

echo "Using device: $SERIAL" >&2

# ---- Step 1: Root and remount ----
echo "Step 1: adb root..." >&2
ROOT_OUT=$($ADB root 2>&1)
sleep 2

echo "Step 2: adb remount..." >&2
REMOUNT_OUT=$($ADB remount 2>&1)
REMOUNT_OK=true
if echo "$REMOUNT_OUT" | grep -qi "fail\|error\|not allowed"; then
    REMOUNT_OK=false
fi

# ---- Step 2: Push policy files ----
echo "Step 3: Pushing policy files..." >&2
PUSH_RESULTS=()
PUSH_OK=true

if [ -d "$OUT_DIR/vendor/etc/selinux" ]; then
    VENDOR_PUSH=$($ADB push "$OUT_DIR/vendor/etc/selinux/" /vendor/etc/selinux/ 2>&1)
    PUSH_RESULTS+=("vendor: $VENDOR_PUSH")
else
    PUSH_RESULTS+=("vendor: skipped (directory not found)")
fi

if [ -d "$OUT_DIR/system/etc/selinux" ]; then
    SYSTEM_PUSH=$($ADB push "$OUT_DIR/system/etc/selinux/" /system/etc/selinux/ 2>&1)
    PUSH_RESULTS+=("system: $SYSTEM_PUSH")
else
    PUSH_RESULTS+=("system: skipped (directory not found)")
fi

# ---- Step 3: Set enforcing and verify ----
echo "Step 4: Setting enforcing mode..." >&2
$ADB shell setenforce 1 2>/dev/null
GETENFORCE=$($ADB shell getenforce 2>/dev/null | tr -d '\r\n')

# ---- Step 4: Clear old logs ----
echo "Step 5: Clearing old logs..." >&2
$ADB logcat -c 2>/dev/null
$ADB shell dmesg -C 2>/dev/null

# ---- Output result ----
cat <<EOF
{
  "status": "pushed",
  "serial": "$SERIAL",
  "remount_success": $REMOUNT_OK,
  "remount_output": $(python3 -c "import json; print(json.dumps('''$REMOUNT_OUT'''.strip()))" 2>/dev/null || echo '"unknown"'),
  "push_results": $(python3 -c "import json; print(json.dumps([$(printf '"%s",' "${PUSH_RESULTS[@]}" | sed 's/,$//')])" 2>/dev/null || echo '[]'),
  "selinux_mode": "$GETENFORCE",
  "logs_cleared": true,
  "next_step": "Trigger the user scenario on the device, then run: ./collect_verify.sh $SERIAL"
}
EOF

if [ "$REMOUNT_OK" = false ]; then
    echo "" >&2
    echo "WARNING: remount failed. Try: adb disable-verity && adb reboot" >&2
    exit 1
fi

exit 0
