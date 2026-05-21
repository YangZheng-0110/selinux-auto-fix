#!/usr/bin/env python3
"""
parse_avc.py - Parse and deduplicate SELinux AVC denial logs.

Usage:
    python parse_avc.py <log_file>
    python parse_avc.py --text "<paste log text>"
    cat logfile.txt | python parse_avc.py -

Output: JSON to stdout with structured AVC records + suggested allow rules.

Exit codes:
    0 - Success, AVCs found
    1 - Error (file not found, bad args)
    2 - No AVCs found in input
"""

import sys
import re
import json
import argparse
from collections import OrderedDict


AVC_PATTERN = re.compile(
    r'avc:\s*denied\s*\{\s*(?P<permissions>[^}]+)\s*\}'
    r'\s*for\s+(?P<details>.*?)'
    r'\s+scontext=(?P<scontext>\S+)'
    r'\s+tcontext=(?P<tcontext>\S+)'
    r'\s+tclass=(?P<tclass>\S+)'
    r'(?:\s+permissive=(?P<permissive>\d))?'
)

PATH_PATTERN = re.compile(r'path="([^"]+)"')
NAME_PATTERN = re.compile(r'name="([^"]+)"')
PID_PATTERN = re.compile(r'pid=(\d+)')
COMM_PATTERN = re.compile(r'comm="([^"]+)"')

MACRO_MAP = {
    ("dir", frozenset(["open", "getattr", "read", "search", "ioctl", "lock"])): "r_dir_perms",
    ("dir", frozenset(["open", "getattr", "read", "search"])): "r_dir_perms",
    ("file", frozenset(["getattr", "open", "read", "ioctl", "lock", "map"])): "r_file_perms",
    ("file", frozenset(["getattr", "open", "read"])): "r_file_perms",
    ("file", frozenset(["getattr", "open", "read", "write", "ioctl", "lock", "map"])): "rw_file_perms",
    ("file", frozenset(["getattr", "open", "read", "write"])): "rw_file_perms",
    ("chr_file", frozenset(["getattr", "open", "read", "write", "ioctl", "lock", "map"])): "rw_file_perms",
    ("chr_file", frozenset(["getattr", "open", "read", "write"])): "rw_file_perms",
    ("chr_file", frozenset(["getattr", "open", "read", "ioctl", "lock", "map"])): "r_file_perms",
    ("chr_file", frozenset(["getattr", "open", "read"])): "r_file_perms",
}

WELL_KNOWN_MACROS = {
    "binder_use": "binder_use({domain})",
    "binder_call": "binder_call({source}, {target})",
    "hwbinder_use": "hwbinder_use({domain})",
    "vndbinder_use": "vndbinder_use({domain})",
    "init_daemon_domain": "init_daemon_domain({domain})",
    "get_prop": "get_prop({domain}, {prop_type})",
    "set_prop": "set_prop({domain}, {prop_type})",
    "r_dir_file": "r_dir_file({domain}, {type})",
    "unix_socket_connect": "unix_socket_connect({from}, {type}, {to})",
    "net_domain": "net_domain({domain})",
    "wakelock_use": "wakelock_use({domain})",
}


def extract_type(context):
    """Extract the type field from a security context string.
    e.g. 'u:r:hal_camera_default:s0' -> 'hal_camera_default'
    """
    parts = context.split(":")
    if len(parts) >= 3:
        return parts[2]
    return context


def extract_detail(details, pattern):
    m = pattern.search(details)
    return m.group(1) if m else None


def parse_avc_line(line):
    """Parse a single AVC denial log line. Returns dict or None."""
    m = AVC_PATTERN.search(line)
    if not m:
        return None

    permissions = sorted(set(m.group("permissions").strip().split()))
    details = m.group("details")

    return {
        "scontext": m.group("scontext"),
        "tcontext": m.group("tcontext"),
        "tclass": m.group("tclass"),
        "permissions": permissions,
        "source_type": extract_type(m.group("scontext")),
        "target_type": extract_type(m.group("tcontext")),
        "path": extract_detail(details, PATH_PATTERN),
        "name": extract_detail(details, NAME_PATTERN),
        "pid": extract_detail(details, PID_PATTERN),
        "comm": extract_detail(details, COMM_PATTERN),
        "permissive": m.group("permissive") == "1" if m.group("permissive") else None,
        "raw_line": line.strip(),
    }


def deduplicate_and_merge(records):
    """Merge records with same (source_type, target_type, tclass).
    Combines permissions and counts occurrences.
    """
    merged = OrderedDict()

    for rec in records:
        key = (rec["source_type"], rec["target_type"], rec["tclass"])
        if key in merged:
            existing = merged[key]
            existing["permissions"] = sorted(set(existing["permissions"]) | set(rec["permissions"]))
            existing["count"] += 1
            if rec["path"] and not existing["path"]:
                existing["path"] = rec["path"]
            if rec["name"] and not existing["name"]:
                existing["name"] = rec["name"]
            if rec["comm"] and not existing["comm"]:
                existing["comm"] = rec["comm"]
            existing["raw_lines"].append(rec["raw_line"])
        else:
            merged[key] = {
                "source_type": rec["source_type"],
                "target_type": rec["target_type"],
                "tclass": rec["tclass"],
                "permissions": list(rec["permissions"]),
                "scontext": rec["scontext"],
                "tcontext": rec["tcontext"],
                "path": rec["path"],
                "name": rec["name"],
                "comm": rec["comm"],
                "permissive": rec["permissive"],
                "count": 1,
                "raw_lines": [rec["raw_line"]],
            }

    return list(merged.values())


def suggest_perm_macro(tclass, permissions):
    """Suggest a permission macro if the permission set is a known pattern."""
    perm_set = frozenset(permissions)
    key = (tclass, perm_set)
    if key in MACRO_MAP:
        return MACRO_MAP[key]
    for (cls, pset), macro in MACRO_MAP.items():
        if cls == tclass and pset.issubset(perm_set):
            return macro
    return None


def generate_allow_rule(rec):
    """Generate an allow rule string from a merged record."""
    source = rec["source_type"]
    target = rec["target_type"]
    tclass = rec["tclass"]
    perms = rec["permissions"]

    macro = suggest_perm_macro(tclass, perms)
    if macro:
        rule = f"allow {source} {target}:{tclass} {macro};"
        alt = f"allow {source} {target}:{tclass} {{ {' '.join(perms)} }};"
        return {"rule": rule, "macro_used": macro, "alternative": alt}
    else:
        perm_str = perms[0] if len(perms) == 1 else f"{{ {' '.join(perms)} }}"
        rule = f"allow {source} {target}:{tclass} {perm_str};"
        return {"rule": rule, "macro_used": None, "alternative": None}


def detect_special_macros(records):
    """Detect if special macros (binder_use, get_prop, etc.) apply."""
    suggestions = []
    domains_needing_binder = set()
    prop_access = {}

    for rec in records:
        s = rec["source_type"]
        t = rec["target_type"]
        tc = rec["tclass"]
        perms = set(rec["permissions"])

        if tc == "binder" and ("call" in perms or "transfer" in perms):
            domains_needing_binder.add(s)

        if tc == "property_service" and "set" in perms:
            if t not in prop_access:
                prop_access[t] = {"get": set(), "set": set()}
            prop_access[t]["set"].add(s)

        if t.endswith("_prop") and tc == "file" and perms & {"read", "open", "getattr", "map"}:
            if t not in prop_access:
                prop_access[t] = {"get": set(), "set": set()}
            prop_access[t]["get"].add(s)

    for domain in domains_needing_binder:
        suggestions.append(f"binder_use({domain})")

    for prop_type, access in prop_access.items():
        for domain in access["set"]:
            suggestions.append(f"set_prop({domain}, {prop_type})")
        for domain in access["get"]:
            suggestions.append(f"get_prop({domain}, {prop_type})")

    return suggestions


def classify_target(rec):
    """Classify what kind of resource the target is, to guide which contexts file to modify."""
    target = rec["target_type"]
    tclass = rec["tclass"]
    path = rec.get("path", "") or ""

    if tclass in ("chr_file",) and path.startswith("/dev/"):
        return {"resource_kind": "device_node", "contexts_file": "file_contexts", "path": path}
    if tclass in ("file", "dir", "lnk_file") and path.startswith("/sys/"):
        return {"resource_kind": "sysfs", "contexts_file": "genfs_contexts", "path": path}
    if tclass in ("file", "dir", "lnk_file") and path.startswith("/proc/"):
        return {"resource_kind": "procfs", "contexts_file": "genfs_contexts", "path": path}
    if tclass == "property_service":
        return {"resource_kind": "property", "contexts_file": "property_contexts", "path": None}
    if tclass == "service_manager":
        return {"resource_kind": "service", "contexts_file": "service_contexts", "path": None}
    if tclass == "hwservice_manager":
        return {"resource_kind": "hwservice", "contexts_file": "hwservice_contexts", "path": None}
    if tclass in ("file", "dir", "lnk_file"):
        return {"resource_kind": "file", "contexts_file": "file_contexts", "path": path}
    if tclass == "binder":
        return {"resource_kind": "binder", "contexts_file": None, "path": None}
    return {"resource_kind": "other", "contexts_file": None, "path": path}


def main():
    parser = argparse.ArgumentParser(description="Parse SELinux AVC denial logs")
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("logfile", nargs="?", help="Path to log file, or '-' for stdin")
    group.add_argument("--text", "-t", help="Raw log text as string")
    args = parser.parse_args()

    if args.text:
        lines = args.text.strip().split("\n")
    elif args.logfile == "-":
        lines = sys.stdin.read().strip().split("\n")
    else:
        try:
            with open(args.logfile, "r", encoding="utf-8", errors="replace") as f:
                lines = f.readlines()
        except FileNotFoundError:
            print(json.dumps({"error": f"File not found: {args.logfile}"}), file=sys.stderr)
            sys.exit(1)

    records = []
    for line in lines:
        rec = parse_avc_line(line)
        if rec:
            records.append(rec)

    if not records:
        result = {
            "status": "no_avc_found",
            "total_lines_scanned": len(lines),
            "avc_count": 0,
            "merged_records": [],
            "suggested_rules": [],
            "special_macros": [],
            "summary_text": "No AVC denial records found in the provided log.",
        }
        print(json.dumps(result, indent=2, ensure_ascii=False))
        sys.exit(2)

    merged = deduplicate_and_merge(records)

    suggested_rules = []
    for i, rec in enumerate(merged):
        rule_info = generate_allow_rule(rec)
        classification = classify_target(rec)
        suggested_rules.append({
            "id": i + 1,
            "source_type": rec["source_type"],
            "target_type": rec["target_type"],
            "tclass": rec["tclass"],
            "permissions": rec["permissions"],
            "count": rec["count"],
            "path": rec["path"],
            "comm": rec["comm"],
            "permissive": rec["permissive"],
            "allow_rule": rule_info["rule"],
            "macro_used": rule_info["macro_used"],
            "alternative_rule": rule_info["alternative"],
            "resource_classification": classification,
        })

    special_macros = detect_special_macros(merged)

    summary_lines = []
    for r in suggested_rules:
        perms = " ".join(r["permissions"])
        summary_lines.append(
            f"#{r['id']} {r['source_type']} -> {r['target_type']}:{r['tclass']} "
            f"{{ {perms} }} (x{r['count']})"
        )

    domains = sorted(set(r["source_type"] for r in suggested_rules))
    target_types = sorted(set(r["target_type"] for r in suggested_rules))
    contexts_files_needed = sorted(set(
        r["resource_classification"]["contexts_file"]
        for r in suggested_rules
        if r["resource_classification"]["contexts_file"]
    ))

    result = {
        "status": "ok",
        "total_lines_scanned": len(lines),
        "raw_avc_count": len(records),
        "merged_count": len(merged),
        "domains_involved": domains,
        "target_types_involved": target_types,
        "contexts_files_to_modify": contexts_files_needed,
        "merged_records": suggested_rules,
        "special_macros": special_macros,
        "summary_text": "\n".join(summary_lines),
    }

    print(json.dumps(result, indent=2, ensure_ascii=False))
    sys.exit(0)


if __name__ == "__main__":
    main()
