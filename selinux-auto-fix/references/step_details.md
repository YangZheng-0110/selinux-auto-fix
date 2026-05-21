# Step Detail Reference

Detailed instructions for steps that need extra context. Read this file when SKILL.md directs you here.

---

## Step 2 Detail: Semantic Analysis Checklist

For each AVC record from Step 1 parse output, answer these questions:

### Question 1: Is the target type too broad?

These types are considered "too broad" — if you see them as `target_type`, you should define a NEW dedicated type:
- `vendor_data_file` → too broad for specific vendor data
- `device` → too broad for a specific device node
- `default_prop` → property not labeled yet
- `tmpfs` → generic tmpfs
- `sysfs` → generic sysfs without specific label
- `proc` → generic procfs

**New type naming convention**: `<purpose>_<resource_type>`
- Examples: `camera_vendor_data_file`, `vendor_my_sysfs_node`, `vendor_my_device`

**New type attribute selection**:

| Resource kind | Required attributes |
|---|---|
| Vendor data file | `file_type, data_file_type, vendor_data_file_type` |
| Vendor device node | `dev_type` |
| Vendor sysfs node | `fs_type, sysfs_type` |
| Vendor property | Use `vendor_restricted_prop()` macro |
| HW service | `hwservice_manager_type` |
| AIDL service | `service_manager_type` |

### Question 2: Which files need to be modified?

| If `resource_classification.contexts_file` is | Modify these files | Also add type declaration in |
|---|---|---|
| `file_contexts` | `file_contexts` in sepolicy dir | `file.te` (new file type) or `device.te` (new device type) |
| `genfs_contexts` | `genfs_contexts` in sepolicy dir | `file.te` (new sysfs/procfs type) |
| `property_contexts` | `property_contexts` in sepolicy dir | `property.te` (new property type) |
| `service_contexts` | `service_contexts` in sepolicy dir | Relevant type declaration file |
| `hwservice_contexts` | `hwservice_contexts` in sepolicy dir | `hwservice.te` (new hwservice type) |

### Question 3: Vendor or System domain?

| If source_type matches... | It's a... | Look for files in... |
|---|---|---|
| Contains `vendor`, `hal_`, or is in vendor sepolicy | Vendor domain | `device/qcom/sepolicy_vndr/` |
| Is `system_server`, `platform_app`, `priv_app` | System domain | `system/sepolicy/` |
| Unknown | Search both, prefer vendor | Start with `device/qcom/sepolicy_vndr/` |

---

## Step 5 Detail: Editing Rules

### Contexts entry format reference

**file_contexts** — path regex rules:
- `(/.*)?` matches directory and all children
- Escape dots in package names: `vendor\.qti\.hardware\.umd@1\.0-service`
- `[0-9]*` for number wildcards: `/dev/cec[0-9]*`
- Sort by path depth (deeper paths first, more specific first)

```
/data/vendor/camera/config(/.*)?   u:object_r:camera_vendor_config_file:s0
/data/vendor/camera(/.*)?          u:object_r:camera_vendor_data_file:s0
```

**property_contexts** — prefix matching:
- Trailing `.` = prefix match (matches all props starting with this)
- No trailing `.` = exact match
- More specific prefixes go first

```
persist.vendor.camera.debug.   u:object_r:vendor_camera_debug_prop:s0
persist.vendor.camera.         u:object_r:vendor_camera_prop:s0
```

**genfs_contexts** — filesystem labeling:
- sysfs paths start from `/devices`, NOT `/sys`
- procfs paths start from root, NOT `/proc`

```
genfscon sysfs /devices/platform/soc/1234.qcom/my_node  u:object_r:vendor_sysfs_my_node:s0
genfscon proc /product/prodID  u:object_r:crestron_prod_info_file:s0
```

**hwservice_contexts** — HIDL interface format:
```
vendor.qti.hardware.umd::IUmd    u:object_r:vendor_hal_umd_hwservice:s0
```

**service_contexts** — AIDL service format:
```
vendor.qti.data.myservice.IMyService/default    u:object_r:vendor_hal_my_service:s0
```

### New .te file creation

1. Look at an existing .te file in the same directory
2. Copy its copyright header exactly
3. Add your content after the header:

```te
<copyright header>

# Type declarations
type <name>, <attributes>;

# Allow rules
allow <domain> <type>:<class> { <perms> };
```

---

## Step 7 Detail: Error Fix Procedures

### neverallow_violation fix procedure

1. Read the error's `source`, `target`, `tclass`, `permissions`
2. Find your allow rule that matches these fields
3. Try fixes IN THIS ORDER (stop at first one that works):
   a. **Replace with macro**: Can you use `hal_client_domain()`, `binder_call()`, or other macro that grants the same access through a legitimate path?
   b. **Change target type**: Is the target type too broad? Define a more specific type that doesn't match the neverallow pattern.
   c. **Route through HAL**: For vendor→system access, can you use a HAL interface instead?
   d. **dontaudit**: As LAST resort: `dontaudit <source> <target>:<class> { <perms> };` — this silently drops the denial without granting access. Add a comment explaining why.

### syntax_error fix procedure

1. Open the file at the reported line number
2. Check for these common issues:
   - Missing `;` at end of line
   - Unmatched `{` or `}`
   - Misspelled keyword (e.g. `alow` instead of `allow`)
   - Missing space between tokens
   - Wrong use of `type` vs `typeattribute`

### duplicate_declaration fix procedure

1. Search all sepolicy files for `type <name>`
2. Your newly added declaration is the duplicate — remove it
3. The original declaration in AOSP/Qualcomm files should stay

### unknown_type fix procedure

1. Determine what kind of type it is:
   - Ends with `_file` → file type → declare in `file.te`
   - Ends with `_device` → device type → declare in `device.te`
   - Ends with `_prop` → property type → declare in `property.te`
   - Ends with `_hwservice` → hw service type → declare in `hwservice.te`
2. Add the declaration with correct attributes (see Step 2 Detail above)
3. If it's an AOSP type that should already exist, you might be editing the wrong partition
