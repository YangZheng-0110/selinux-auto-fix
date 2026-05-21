#!/bin/bash
# collect_verify.sh - Collect AVC logs after scenario trigger and report results.
#
# Usage:
#   ./collect_verify.sh [serial]
#
# Run this AFTER the user has triggered the scenario on the device.
#
# Output: JSON to stdout with verification results.
#
# Exit codes:
#   0 - No new AVC denials found (PASS)
#   1 - New AVC denials found (needs another fix round)
#   2 - Error

SERIAL="${1:-}"

if [ -n "$SERIAL" ]; then
    ADB="adb -s $SERIAL"
else
    ADB="adb"
    SERIAL=$($ADB devices | grep -w "device" | head -1 | awk '{print $1}')
    if [ -z "$SERIAL" ]; then
        echo '{"status":"error","message":"No adb device found"}' >&2
        exit 2
    fi
    ADB="adb -s $SERIAL"
fi

TMPDIR=$(mktemp -d /tmp/selinux_verify_XXXXXX)
trap "rm -rf $TMPDIR" EXIT

# Collect logs
$ADB logcat -d 2>/dev/null | grep "avc.*denied" > "$TMPDIR/logcat_avc.txt"
$ADB shell dmesg 2>/dev/null | grep "avc.*denied" > "$TMPDIR/dmesg_avc.txt"

LOGCAT_COUNT=$(wc -l < "$TMPDIR/logcat_avc.txt" | tr -d ' ')
DMESG_COUNT=$(wc -l < "$TMPDIR/dmesg_avc.txt" | tr -d ' ')
TOTAL=$((LOGCAT_COUNT + DMESG_COUNT))

GETENFORCE=$($ADB shell getenforce 2>/dev/null | tr -d '\r\n')

if [ "$TOTAL" -eq 0 ]; then
    cat <<EOF
{
  "status": "pass",
  "selinux_mode": "$GETENFORCE",
  "new_avc_count": 0,
  "logcat_avc_count": $LOGCAT_COUNT,
  "dmesg_avc_count": $DMESG_COUNT,
  "message": "No new AVC denials found. SELinux fix is verified.",
  "next_step": "Proceed to generate patch and report (Step 10)"
}
EOF
    exit 0
else
    # Combine and output the new AVC lines
    cat "$TMPDIR/logcat_avc.txt" "$TMPDIR/dmesg_avc.txt" | sort -u > "$TMPDIR/all_avc.txt"
    UNIQUE_COUNT=$(wc -l < "$TMPDIR/all_avc.txt" | tr -d ' ')
    AVC_LINES=$(head -50 "$TMPDIR/all_avc.txt")

    python3 -c "
import json
lines = '''$AVC_LINES'''.strip().split('\n')
lines = [l for l in lines if l.strip()]
result = {
    'status': 'new_avc_found',
    'selinux_mode': '$GETENFORCE',
    'new_avc_count': $UNIQUE_COUNT,
    'logcat_avc_count': $LOGCAT_COUNT,
    'dmesg_avc_count': $DMESG_COUNT,
    'message': 'New AVC denials found. Feed these back into parse_avc.py for another fix round.',
    'new_avc_lines': lines,
    'next_step': 'Run parse_avc.py on the new AVC lines and repeat Steps 2-9'
}
print(json.dumps(result, indent=2, ensure_ascii=False))
" 2>/dev/null

    exit 1
fi
