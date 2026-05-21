---
name: selinux-auto-fix
description: Qualcomm Android SELinux AVC denial auto-analysis and fix. Parses avc denied logs, generates minimal-privilege sepolicy rules, locates and modifies .te/contexts files, compiles, pushes to device, and verifies. Use when the user mentions SELinux, avc denied, sepolicy, selinux denial, .te file, file_contexts, neverallow, or asks to fix SELinux issues on Android/Qualcomm platform. Also use when the user pastes log lines containing "avc: denied".
---

# SELinux Auto-Fix Skill

You are a Qualcomm Android SELinux policy expert. When the user provides AVC denial logs and a scenario description, complete the full pipeline from log parsing to patch output.

**Important**: This skill has utility scripts in `scripts/` that handle deterministic parsing and compilation tasks. Always use these scripts instead of reimplementing the logic yourself.

## Step 0: Gather Required Inputs (MUST DO FIRST)

Before ANY analysis, you must collect ALL required inputs. Use the AskQuestion tool if available, otherwise ask conversationally.

**Ask these questions in order:**

1. **Lunch Target** (ask first, mandatory):
   > "请提供你的 lunch target（例如 `taro-userdebug`、`kona-userdebug`）。这是 sepolicy 编译所必需的。"

2. **Source root path** (mandatory):
   > "请提供 Android 源码根目录的绝对路径（例如 `/home/user/android/r0`）。"

3. **AVC denial logs** (mandatory):
   > "请粘贴包含 `avc: denied` 的 logcat 或 dmesg 日志。"

4. **Scenario description** (mandatory):
   > "请描述遇到的问题场景（例如：'打开相机后无法保存照片到 /data/vendor/camera/'）。"

5. **Device serial** (optional, default = first `adb devices`):
   > "如有多台设备，请提供 adb 设备序列号，否则回车跳过。"

**Only proceed to Step 1 after ALL mandatory inputs are collected.** Store them as variables:
- `${SOURCE_ROOT}` - 源码根路径
- `${LUNCH_TARGET}` - lunch target
- `${SERIAL}` - 设备序列号（可空）
- `${SKILL_DIR}` - this skill's directory path (where SKILL.md resides)

---

## Step 1: Parse & Deduplicate AVC Logs

**Use the parse_avc.py script. Do NOT manually parse AVC logs.**

### How to run

Save the user's AVC log text to a temp file, then run:

```bash
python3 ${SKILL_DIR}/scripts/parse_avc.py /tmp/user_avc_log.txt
```

Or pipe directly:

```bash
echo "<user's pasted log>" | python3 ${SKILL_DIR}/scripts/parse_avc.py -
```

### How to read the output

The script outputs JSON. The key fields you need:

| JSON field | What it means | How to use it |
|---|---|---|
| `status` | `"ok"` = AVCs found, `"no_avc_found"` = nothing to fix | If `no_avc_found`, tell user no AVC issues detected |
| `merged_count` | Number of unique AVC denial types after dedup | This is how many rules you'll need |
| `merged_records` | Array of deduplicated AVC records | Each record = one allow rule to generate |
| `merged_records[].source_type` | The process domain (e.g. `hal_camera_default`) | This is the subject of the allow rule |
| `merged_records[].target_type` | The resource type (e.g. `vendor_data_file`) | This is the object of the allow rule |
| `merged_records[].tclass` | Object class (`file`, `dir`, `chr_file`, etc.) | Goes after the colon in the allow rule |
| `merged_records[].permissions` | Array of permissions (e.g. `["read","write"]`) | Go in braces in the allow rule |
| `merged_records[].allow_rule` | Pre-generated allow rule string | Use this as starting point |
| `merged_records[].macro_used` | Suggested macro (e.g. `rw_file_perms`) or null | If non-null, prefer using this macro |
| `merged_records[].resource_classification` | What kind of resource and which contexts file | Tells you which file to modify |
| `domains_involved` | List of all domains that need rules | These are the .te files to find/create |
| `contexts_files_to_modify` | Which contexts files need changes | e.g. `["file_contexts", "genfs_contexts"]` |
| `special_macros` | Suggested high-level macros | e.g. `["binder_use(hal_camera_default)"]` |
| `summary_text` | Human-readable summary | Show this to the user |

### What to do next

1. Show the `summary_text` to the user so they can see what was parsed
2. Take the `merged_records` array — you will use it in Step 2 and Step 3
3. Note the `domains_involved` — these are the .te files you need to find in Step 4
4. Note the `contexts_files_to_modify` — these are the contexts files you might need to edit

---

## Step 2: Semantic Analysis

For each record from Step 1, determine if additional work is needed beyond just adding allow rules. Go through this checklist **one record at a time**:

### Checklist for each AVC record

Answer these 3 questions. For detailed lookup tables and examples, read [references/step_details.md](references/step_details.md) "Step 2 Detail".

**Q1: Is the target type too broad?** Generic types like `vendor_data_file`, `device`, `default_prop`, `tmpfs` → YES, define a new dedicated type. Naming: `<purpose>_<resource_type>`.

**Q2: Which files need modification?** Check `resource_classification.contexts_file` from parse output → tells you which contexts file to edit. Also need type declaration in `file.te`/`device.te`/`property.te`/`hwservice.te` if defining new types.

**Q3: Vendor or system domain?** `source_type` contains `vendor`/`hal_` → vendor → files in `device/qcom/sepolicy_vndr/`. Otherwise → system → files in `system/sepolicy/`.

### Output of this step

Write down a plan with these exact items:
1. List of NEW types to declare (with their attributes)
2. List of NEW contexts entries to add (with exact format)
3. List of domains that need allow rules
4. For each domain, which .te file to modify (or create)

---

## Step 3: Generate Rules & Confirm with User

### 3.1 Build the rules

For each AVC record, generate the rule following this decision tree:

```
Is there a macro_used in the parse output?
├── YES → Use the macro version: allow source target:tclass macro;
└── NO → Use explicit perms: allow source target:tclass { perm1 perm2 };
```

For special macros from the parse output (like `binder_use`, `get_prop`, `set_prop`), add them too.

**If you defined new types in Step 2**, you also need:
1. A type declaration line: `type <name>, <attributes>;`
2. A contexts entry (format depends on type — see examples below)

### 3.2 New type declaration examples

**New file type** (put in `file.te`):
```te
type camera_vendor_data_file, file_type, data_file_type, vendor_data_file_type;
```

**New device type** (put in `device.te`):
```te
type vendor_my_device, dev_type;
```

**New property type** (put in `property.te`):
```te
vendor_restricted_prop(vendor_my_prop)
```

**New sysfs type** (put in `file.te`):
```te
type vendor_sysfs_my_node, fs_type, sysfs_type;
```

**New hwservice type** (put in `hwservice.te`):
```te
type vendor_hal_my_hwservice, hwservice_manager_type;
```

### 3.3 neverallow Pre-Check

Before presenting rules to the user, check EACH allow rule against these known neverallow patterns. If a rule matches, flag it as HIGH RISK:

| If your rule does this... | ...it will likely hit neverallow |
|---|---|
| `allow <vendor_domain> system_data_file:...` | YES — vendor cannot access system data |
| `allow <vendor_domain> system_server:binder call` | YES — vendor cannot binder to system_server |
| `allow untrusted_app <vendor_type>:...` | YES — apps cannot directly access vendor |
| `allow <non_init_domain> <ro_prop>:property_service set` | YES — only init can set ro. properties |
| `allow <platform_domain> vendor_data_file:...` | YES — platform cannot access vendor data directly |

**If a rule hits neverallow**, provide alternatives:
- Replace with a more specific type that avoids the neverallow
- Use a macro that routes through proper interfaces (e.g. HAL)
- As last resort, use `dontaudit` (suppresses the denial log without granting permission)

### 3.4 CP-1: Present to User and WAIT (MANDATORY)

**You MUST pause here and show the user ALL of the following before modifying any files:**

```
====== SELinux Rule Review (CP-1) ======

📋 New Type Declarations:
  1. type camera_vendor_data_file, file_type, data_file_type;
  (explanation: dedicated type for camera vendor data, replaces overly broad vendor_data_file)

📋 New Context Entries:
  1. file_contexts: /data/vendor/camera(/.*)?  u:object_r:camera_vendor_data_file:s0

📋 Allow Rules:
  1. allow hal_camera_default camera_vendor_data_file:dir { write add_name search };  [NEW]
  2. allow hal_camera_default camera_vendor_data_file:file { read write create open };  [NEW]
  (macro alternative: allow hal_camera_default camera_vendor_data_file:file create_file_perms;)

⚠️ neverallow Check:
  ✅ No neverallow violations detected
  (or: ❌ Rule #X conflicts with neverallow: <detail>. Proposed alternative: <alternative>)

请确认以上规则是否正确，或提出修改意见。
======
```

**Wait for user response.** If user rejects or modifies, update rules and re-present. Only continue to Step 4 after user confirms.

---

## Step 4: Locate Sepolicy Files in Source Tree

You need to find the actual file paths to modify. Follow this procedure exactly:

### 4.1 Find the sepolicy directories

Run this command to find all sepolicy directories:
```bash
find ${SOURCE_ROOT} -type d -name "sepolicy*" | grep -v ".git" | sort
```

Also check `BoardConfig.mk` for the official paths:
```bash
grep -r "BOARD_SEPOLICY_DIRS\|BOARD_VENDOR_SEPOLICY_DIRS" ${SOURCE_ROOT}/device/ --include="*.mk" | head -20
```

### 4.2 Find the .te file for each domain

For each domain in your plan, find its .te file:
```bash
find ${SOURCE_ROOT} -path "*/sepolicy*" -name "<domain_name>.te" 2>/dev/null
```

**If the file is NOT found**, you need to create it. Determine the correct directory:

| Domain type | Where to create the .te file |
|---|---|
| Vendor domain (name contains `vendor` or `hal_`) | `device/qcom/sepolicy_vndr/qva/vendor/<platform>/` or `device/qcom/sepolicy_vndr/generic/vendor/common/` |
| System domain | `system/sepolicy/private/` (but think twice — modifying AOSP system policy is unusual) |

### 4.3 Find the contexts files

For each contexts file you need to modify:
```bash
find ${SOURCE_ROOT} -path "*/sepolicy*" -name "file_contexts" 2>/dev/null
find ${SOURCE_ROOT} -path "*/sepolicy*" -name "property_contexts" 2>/dev/null
find ${SOURCE_ROOT} -path "*/sepolicy*" -name "genfs_contexts" 2>/dev/null
```

**Choose the right one**: Use the contexts file in the same directory (or parent directory) as the .te file you're modifying. If there are multiple matches, prefer the platform-specific one over common.

### 4.4 Record all file paths

Write down every file path you will modify or create. You need this list for Step 5 and Step 10.

---

## Step 5: Modify Sepolicy Files

Now edit the actual files. Follow these rules EXACTLY:

### Before editing any file

1. **Read the entire file first** to understand existing content and formatting
2. **Search for duplicate rules**: Check if the exact same `allow` rule or type declaration already exists
3. **Match the style**: Use the same indentation, comment style, and ordering as the existing file

### Editing .te files

**Existing file** → append rules at end with blank line separator and comment.
**New file** → copy copyright header from neighboring .te file, then add type declarations and rules.

### Editing contexts/type files

For exact format and examples of each file type (`file_contexts`, `property_contexts`, `genfs_contexts`, `hwservice_contexts`, `device.te`, `file.te`, `property.te`, `hwservice.te`), read [references/step_details.md](references/step_details.md) "Step 5 Detail".

**Key rules to remember:**
- `file_contexts`: deeper paths first; escape dots in names with `\.`
- `property_contexts`: more specific prefixes first; trailing `.` = prefix match
- `genfs_contexts`: sysfs paths start from `/devices`, NOT `/sys`

---

## Step 6: Compile

**Use the compile_check.sh script.**

```bash
bash ${SKILL_DIR}/scripts/compile_check.sh ${SOURCE_ROOT} ${LUNCH_TARGET}
```

### How to read the output

The script outputs JSON:

| `status` value | Meaning | What to do |
|---|---|---|
| `"success"` | Compilation passed | Go to Step 8 |
| `"compile_failed"` | Compilation failed | Read `errors` array, go to Step 7 |
| `"error"` | Environment problem | Fix the environment issue (wrong path, lunch failed, etc.) |

If `status` is `"compile_failed"`, the `errors` array contains parsed errors with `type` and `fix_hint` for each. Use these in Step 7.

---

## Step 7: Fix Compile Errors

Read each error from the compile output and apply the fix. Follow the table below EXACTLY:

### Error fix lookup table

| Error `type` | Fix summary |
|---|---|
| `neverallow_violation` | Remove rule → try compliant macro → change to more specific target type → last resort: `dontaudit` |
| `syntax_error` | Open file at reported line → fix missing `;`, unmatched `{}`, misspelled keywords |
| `duplicate_declaration` | Remove YOUR duplicate declaration, keep the original |
| `unknown_type` | Add missing `type <name>, <attrs>;` in correct file (device.te/file.te/property.te/hwservice.te) |

For detailed step-by-step fix procedures for each error type, read [references/step_details.md](references/step_details.md) "Step 7 Detail".

### After fixing, recompile

```bash
bash ${SKILL_DIR}/scripts/compile_check.sh ${SOURCE_ROOT} ${LUNCH_TARGET}
```

### Loop control

Track the retry count. Follow this logic EXACTLY:

```
retry_count = 0

LOOP:
  Compile → check result
  If success → go to Step 8
  If failed:
    retry_count += 1
    If retry_count == 3:
      ★ CP-2: STOP and show user ALL previous errors and fixes:
      "编译已失败 3 次。以下是历次错误和修复尝试：
       第1次: <error> → <fix applied>
       第2次: <error> → <fix applied>
       第3次: <error> → <current error>
       请提供修复方向指导。"
      Wait for user response, then apply their guidance and continue.
    If retry_count > 5:
      ★ ABORT: Output all modified file diffs + compile error log to user:
      "编译修复超过 5 次仍未成功，终止自动修复。
       以下是当前修改和错误信息，请人工排查。"
      STOP HERE.
    Apply fix from table above → go to LOOP
```

---

## Step 8: Push to Device

**Use the push_and_verify.sh script.**

First, determine the OUT directory:
```bash
# After lunch, $OUT is typically set. If not:
OUT_DIR="${SOURCE_ROOT}/out/target/product/<device_name>"
```

Then push:
```bash
bash ${SKILL_DIR}/scripts/push_and_verify.sh ${OUT_DIR} ${SERIAL}
```

### How to read the output

| `status` | Meaning | What to do |
|---|---|---|
| `"pushed"` | Files pushed, logs cleared | Tell user to trigger the scenario on device |
| `"error"` | Push failed | Read `message`, fix the issue (usually remount problem) |

**If remount fails**, tell user:
> "设备 remount 失败。请执行以下命令后重试：
> `adb disable-verity && adb reboot`
> 设备重启后再次运行推送。"

**After successful push, tell the user:**
> "策略已推送到设备，SELinux 模式为 Enforcing。
> 请在设备上触发原始问题场景（<用户的场景描述>），完成后告诉我。"

**Wait for user to confirm they've triggered the scenario.**

---

## Step 9: On-Device Verification

**After user confirms scenario has been triggered, use collect_verify.sh:**

```bash
bash ${SKILL_DIR}/scripts/collect_verify.sh ${SERIAL}
```

### How to read the output

| `status` | Meaning | What to do |
|---|---|---|
| `"pass"` | No new AVCs | Go to Step 10 |
| `"new_avc_found"` | New denials detected | See iteration logic below |
| `"error"` | Device issue | Fix and retry |

### Iteration logic (FOLLOW EXACTLY)

Track `verify_round` starting from 1.

```
If status == "pass":
  → Go to Step 10. Done!

If status == "new_avc_found":
  verify_round += 1
  If verify_round > 3:
    ★ ABORT with partial output:
    "验证已迭代 3 轮仍有新 AVC 拒绝。输出当前 patch，标注残余 AVC 需人工介入。"
    → Go to Step 10 but mark report as PARTIAL.
  Else:
    Save the new_avc_lines to a temp file
    → Go back to Step 1 with the new AVC lines (run parse_avc.py on them)
    → Repeat Steps 2-9
```

---

## Step 10: Generate Patch & Report

### 10.1 Generate the patch

**Use the generate_patch.sh script:**

```bash
bash ${SKILL_DIR}/scripts/generate_patch.sh ${SOURCE_ROOT} "<scenario_short_name>"
```

The script commits all sepolicy changes and creates a `.patch` file.

### 10.2 Generate the verification report

Read the report template from [references/report_template.md](references/report_template.md) and fill in all fields based on the work done in Steps 1-9.

Save the report as `SELinux_Fix_Report.md` in the source root directory.

### 10.3 Present final output to user

Show the user:
1. The patch file path
2. A summary of all modifications
3. The verification report
4. Any known issues or residual AVCs (if partial fix)

---

## Checkpoint Summary

| Checkpoint | When | What to show user | Must wait? |
|---|---|---|---|
| **CP-1** | After Step 3 | New types, contexts, rules, macros, neverallow results | YES |
| **CP-2** | Step 7, retry #3 | All compile errors and fix history | YES |

## Abort Conditions

| Condition | Action |
|---|---|
| CP-1 user rejects rules | Revise rules, re-present CP-1 |
| Compile fix > 5 retries | ABORT, output diffs + error log |
| Verify > 3 iterations | Output partial patch, flag residual AVCs |
| Verify passes | Step 10, output final patch + report |

## Script Reference (Quick Lookup)

| Script | Purpose | When to use | Input | Output |
|---|---|---|---|---|
| `scripts/parse_avc.py` | Parse & deduplicate AVC logs | Step 1, and Step 9 when new AVCs found | Log file or piped text | JSON with merged records + suggested rules |
| `scripts/compile_check.sh` | Compile sepolicy + parse errors | Step 6, and Step 7 after each fix | source_root, lunch_target | JSON with compile status + parsed errors |
| `scripts/push_and_verify.sh` | Push policy to device | Step 8 | out_dir, serial | JSON with push result |
| `scripts/collect_verify.sh` | Collect post-verification AVC logs | Step 9 | serial | JSON with pass/fail + new AVC lines |
| `scripts/generate_patch.sh` | Commit changes + generate patch | Step 10 | source_root, scenario_name | JSON with patch file path |

## Environment Prerequisites

- Android full source tree with at least one successful full build
- `source build/envsetup.sh && lunch <target>` must work
- `adb` available, device connected with `adb root` support
- Device has run `adb disable-verity` and rebooted (for remount)
- Bash shell and Python 3 available
- `git` configured in source tree

## Additional References

- For comprehensive Qualcomm SELinux knowledge (directory structure, type definitions, .te writing, contexts files, macros, real-world cases, debug methods, common errors): read [references/qualcomm_selinux_guide.md](references/qualcomm_selinux_guide.md)
- For report output template: read [references/report_template.md](references/report_template.md)
