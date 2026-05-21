#!/bin/bash
# compile_check.sh - Compile SELinux policy and parse errors.
#
# Usage:
#   ./compile_check.sh <source_root> <lunch_target>
#
# Output: JSON to stdout with compile result and parsed errors.
#
# Exit codes:
#   0 - Compile succeeded
#   1 - Compile failed (errors in JSON output)
#   2 - Bad arguments or environment issue

set -o pipefail

SOURCE_ROOT="${1:?Usage: compile_check.sh <source_root> <lunch_target>}"
LUNCH_TARGET="${2:?Usage: compile_check.sh <source_root> <lunch_target>}"

if [ ! -d "$SOURCE_ROOT" ]; then
    echo '{"status":"error","message":"Source root directory not found: '"$SOURCE_ROOT"'"}' >&2
    exit 2
fi

if [ ! -f "$SOURCE_ROOT/build/envsetup.sh" ]; then
    echo '{"status":"error","message":"build/envsetup.sh not found in source root"}' >&2
    exit 2
fi

COMPILE_LOG=$(mktemp /tmp/sepolicy_compile_XXXXXX.log)
trap "rm -f $COMPILE_LOG" EXIT

cd "$SOURCE_ROOT" || exit 2

# Source build environment and lunch
# shellcheck disable=SC1091
source build/envsetup.sh > /dev/null 2>&1
lunch "$LUNCH_TARGET" > /dev/null 2>&1
if [ $? -ne 0 ]; then
    echo '{"status":"error","message":"lunch '"$LUNCH_TARGET"' failed"}' >&2
    exit 2
fi

echo "Compiling sepolicy..." >&2

# Try incremental sepolicy compile
make selinux_policy -j"$(nproc)" > "$COMPILE_LOG" 2>&1
COMPILE_EXIT=$?

if [ $COMPILE_EXIT -eq 0 ]; then
    cat <<EOF
{
  "status": "success",
  "message": "SELinux policy compiled successfully",
  "errors": [],
  "error_count": 0,
  "log_file": "$COMPILE_LOG"
}
EOF
    exit 0
fi

# Parse errors from compile log
NEVERALLOW_ERRORS=$(grep -c "neverallow.*violated\|neverallow check failed" "$COMPILE_LOG" 2>/dev/null || echo 0)
SYNTAX_ERRORS=$(grep -c "syntax error\|unexpected" "$COMPILE_LOG" 2>/dev/null || echo 0)
DUPLICATE_ERRORS=$(grep -c "duplicate\|already defined" "$COMPILE_LOG" 2>/dev/null || echo 0)
UNKNOWN_TYPE_ERRORS=$(grep -c "unknown type\|not defined\|is not defined" "$COMPILE_LOG" 2>/dev/null || echo 0)

# Extract error lines (last 100 lines of log for context)
ERROR_LINES=$(tail -100 "$COMPILE_LOG" | grep -i "error\|denied\|violated\|failed\|unknown\|duplicate" | head -30)

# Build JSON output with parsed errors
python3 -c "
import json, sys

errors = []

log_file = '$COMPILE_LOG'
with open(log_file, 'r', errors='replace') as f:
    log_content = f.read()

# Parse neverallow violations
import re
for m in re.finditer(r'neverallow.*?violated.*?(?:allow\s+(\S+)\s+(\S+):(\S+)\s+\{?([^};]+)\}?)', log_content):
    errors.append({
        'type': 'neverallow_violation',
        'source': m.group(1) if m.group(1) else '',
        'target': m.group(2) if m.group(2) else '',
        'tclass': m.group(3) if m.group(3) else '',
        'permissions': m.group(4).strip() if m.group(4) else '',
        'raw': m.group(0)[:300],
        'fix_hint': 'Remove the violating allow rule, replace with a compliant macro, or use dontaudit'
    })

# Parse syntax errors
for m in re.finditer(r'(.*?\.te):(\d+).*?(syntax error|unexpected\s+\S+)', log_content):
    errors.append({
        'type': 'syntax_error',
        'file': m.group(1),
        'line': int(m.group(2)),
        'detail': m.group(3),
        'raw': m.group(0)[:300],
        'fix_hint': 'Check for missing semicolons, unmatched braces, or invalid keywords'
    })

# Parse duplicate declarations
for m in re.finditer(r'(duplicate|already defined).*?(?:type\s+)?(\S+)', log_content, re.IGNORECASE):
    errors.append({
        'type': 'duplicate_declaration',
        'name': m.group(2),
        'raw': m.group(0)[:300],
        'fix_hint': 'Remove the duplicate type/rule declaration'
    })

# Parse unknown types
for m in re.finditer(r'(unknown type|is not defined).*?(\S+)', log_content, re.IGNORECASE):
    errors.append({
        'type': 'unknown_type',
        'name': m.group(2),
        'raw': m.group(0)[:300],
        'fix_hint': 'Add type declaration: type <name>, <attributes>;'
    })

# Deduplicate
seen = set()
unique_errors = []
for e in errors:
    key = (e['type'], e.get('raw','')[:100])
    if key not in seen:
        seen.add(key)
        unique_errors.append(e)

result = {
    'status': 'compile_failed',
    'error_count': len(unique_errors),
    'neverallow_count': int('$NEVERALLOW_ERRORS'),
    'syntax_error_count': int('$SYNTAX_ERRORS'),
    'duplicate_count': int('$DUPLICATE_ERRORS'),
    'unknown_type_count': int('$UNKNOWN_TYPE_ERRORS'),
    'errors': unique_errors,
    'log_tail': log_content[-2000:] if len(log_content) > 2000 else log_content,
    'log_file': log_file,
}

print(json.dumps(result, indent=2, ensure_ascii=False))
" 2>/dev/null

exit 1
