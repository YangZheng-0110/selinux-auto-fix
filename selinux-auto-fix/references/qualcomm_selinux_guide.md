# Qualcomm Android SELinux Reference Guide

> Based on LA.VENDOR.13.2.2 / LA.QSSI.13.0 (Android 13)

## Table of Contents

1. [SELinux Basics](#1-selinux-basics)
2. [Qualcomm Directory Structure](#2-qualcomm-directory-structure)
3. [Core File Types](#3-core-file-types)
4. [Type Enforcement (.te) Writing](#4-type-enforcement-te-writing)
5. [Context Files](#5-context-files)
6. [Macros & Permission Templates](#6-macros--permission-templates)
7. [Real-World Cases](#7-real-world-cases)
8. [New Feature Decision Flow](#8-new-feature-decision-flow)
9. [Debug Methods](#9-debug-methods)
10. [Common Errors & Solutions](#10-common-errors--solutions)
11. [Compilation & Verification](#11-compilation--verification)
12. [Best Practices](#12-best-practices)

---

## 1. SELinux Basics

### Security Context Format

```
user:role:type:sensitivity
  u  : object_r : vendor_hal_umd_qti_exec : s0
```

- **user**: Android always `u`
- **role**: process = `r`, file = `object_r`
- **type**: core part, all rules based on type
- **sensitivity**: Android always `s0`

### Rule Syntax

```
allow source_type target_type:object_class { permissions };
```

### Treble Partition Policy (Android 8.0+)

| Partition | Policy source | Notes |
|---|---|---|
| system | `system/sepolicy/public` + `private` | AOSP platform |
| system_ext | `device/qcom/sepolicy/generic/` | Qualcomm system_ext |
| product | `device/qcom/sepolicy/generic/product/` | Product partition |
| vendor | `device/qcom/sepolicy_vndr/` | OEM policy (primary edit area) |

**Key rule: vendor policy cannot reference system private types.**

---

## 2. Qualcomm Directory Structure

### Vendor Policy (LA.VENDOR)

```
device/qcom/sepolicy_vndr/
├── SEPolicy.mk                          ← Build entry, defines BOARD_SEPOLICY_DIRS
├── generic/vendor/
│   ├── common/                          ← All-platform common vendor policy
│   │   ├── *.te
│   │   ├── file_contexts
│   │   ├── property_contexts
│   │   ├── service_contexts
│   │   ├── hwservice_contexts
│   │   ├── genfs_contexts
│   │   └── ...
│   ├── kona/                            ← Kona platform specific
│   ├── taro/
│   ├── lahaina/
│   └── ...
└── qva/vendor/
    ├── common/                          ← QVA common (Qualcomm value-add)
    │   ├── *.te
    │   ├── file_contexts
    │   └── ...
    ├── kona/                            ← Kona QVA ★ Primary edit area
    │   ├── device.te
    │   ├── file.te
    │   ├── property.te
    │   ├── hwservice.te
    │   ├── file_contexts
    │   ├── property_contexts
    │   ├── genfs_contexts
    │   ├── hal_camera.te
    │   ├── vendor_init.te
    │   └── ...
    └── test/                            ← userdebug/eng only
```

### System Policy (LA.QSSI)

```
system/sepolicy/
├── public/              ← Visible to vendor (type & attribute declarations)
├── private/             ← System-internal only
├── vendor/              ← AOSP base policy for vendor
└── prebuilts/api/       ← Historical API snapshots (compatibility)
```

### Build Include Order

```makefile
BOARD_SEPOLICY_DIRS := \
    device/qcom/sepolicy_vndr \
    device/qcom/sepolicy_vndr/generic/vendor/common \
    device/qcom/sepolicy_vndr/generic/vendor/common/attribute \
    device/qcom/sepolicy_vndr/qva/vendor/common \
    device/qcom/sepolicy_vndr/generic/vendor/<platform> \
    device/qcom/sepolicy_vndr/qva/vendor/<platform>
```

Same-name files are merged in directory order; platform-specific rules overlay common.

---

## 3. Core File Types

| File | Purpose | When to modify |
|---|---|---|
| `*.te` | Type Enforcement rules | Add/modify process permissions |
| `device.te` | Device node types (`dev_type`) | New /dev/ node |
| `file.te` | File types (`file_type`) | New labeled file/dir |
| `property.te` | Property types | New vendor property |
| `hwservice.te` | HW Service types | New HIDL HAL service |
| `file_contexts` | Path → label mapping | New file/exec/device node |
| `property_contexts` | Property prefix → label | New property |
| `service_contexts` | AIDL service → label | New AIDL service |
| `hwservice_contexts` | HIDL interface → label | New HIDL service |
| `genfs_contexts` | sysfs/procfs → label | Access sysfs/procfs |
| `vndservice_contexts` | Vendor binder service → label | Vendor binder service |

### File Modification Decision Matrix

```
What do you need?
├── New daemon/service
│   ├── 1. Create xxx.te → domain, exec type, rules
│   ├── 2. Modify file_contexts → label executable
│   └── 3. Possibly service_contexts / hwservice_contexts
├── New device node /dev/xxx
│   ├── 1. device.te → type xxx_device, dev_type;
│   ├── 2. file_contexts → /dev/xxx label
│   └── 3. Allow rules in related .te
├── New vendor property
│   ├── 1. property.te → vendor_restricted_prop(xxx_prop);
│   ├── 2. property_contexts → prefix mapping
│   └── 3. set_prop/get_prop in related .te
├── New data directory
│   ├── 1. file.te → type xxx_data_file, file_type, data_file_type;
│   ├── 2. file_contexts → /data/vendor/xxx label
│   └── 3. Allow rules for dir/file ops
├── sysfs/procfs access
│   ├── 1. file.te → type xxx_sysfs, fs_type, sysfs_type;
│   ├── 2. genfs_contexts → genfscon sysfs /path label
│   └── 3. Allow read rules
└── New HIDL HAL service
    ├── 1. hwservice.te → type, hwservice_manager_type
    ├── 2. hwservice_contexts → interface mapping
    ├── 3. Create xxx.te → hal_server_domain + hal_client_domain
    └── 4. file_contexts → label HAL executable
```

---

## 4. Type Enforcement (.te) Writing

### Type Definitions

```te
# Process domain
type vendor_hal_umd_qti, domain;
type vendor_hal_umd_qti_exec, file_type, vendor_file_type, exec_type;

# Device type (in device.te)
type vendor_cec_device, dev_type;

# File type (in file.te)
type vendor_sysfs_hdmi, fs_type, sysfs_type, mlstrustedobject;
type crestron_data_file, file_type, data_file_type, core_data_file_type;

# Property type (in property.te)
vendor_restricted_prop(vendor_umd_prop)
# Expands to: type vendor_umd_prop, property_type, vendor_property_type, restricted_vendor_property_type;

# HW Service type (in hwservice.te)
type vendor_hal_umd_hwservice, hwservice_manager_type, protected_hwservice;
```

### Object Classes & Common Permissions

| Class | Meaning | Common permissions |
|---|---|---|
| `file` | Regular file | `read write open create getattr setattr unlink ioctl map lock` |
| `dir` | Directory | `read write open create add_name remove_name search getattr` |
| `chr_file` | Char device | `read write open ioctl` |
| `blk_file` | Block device | `read write open ioctl` |
| `sock_file` | Socket file | `read write create unlink setattr` |
| `lnk_file` | Symlink | `read getattr` |
| `property_service` | Property svc | `set` |
| `service_manager` | Service mgr | `find add list` |
| `hwservice_manager` | HW svc mgr | `find add list` |
| `binder` | Binder IPC | `call transfer` |
| `process` | Process ops | `fork transition signal sigkill ptrace` |
| `capability` | Linux caps | `net_admin sys_admin dac_override dac_read_search chown fowner` |

### Permission Macros

```te
r_file_perms  → { getattr open read ioctl lock map }
rw_file_perms → { r_file_perms write }
create_file_perms → { rw_file_perms create setattr unlink }
r_dir_perms → { open getattr read search ioctl lock }
create_dir_perms → { r_dir_perms write add_name remove_name }
create_socket_perms → { create bind connect read write ... }
```

### typeattribute

```te
typeattribute vendor_hal_umd_qti hal_camera_client;
typeattribute vendor_hal_umd_qti hal_audio_client;
```

### allowxperm (ioctl fine-grained control)

```te
allowxperm crestron_system self:udp_socket ioctl { 0x8946 0x8931 };
```

### Conditional compilation

```te
userdebug_or_eng(`
    allow vendor_qms logd:unix_socket connectto;
')
```

---

## 5. Context Files

### file_contexts

```
# Executable
/vendor/bin/hw/vendor\.qti\.hardware\.umd@1\.0-service    u:object_r:vendor_hal_umd_qti_exec:s0

# Device node
/dev/cec[0-9]*    u:object_r:vendor_cec_device:s0

# Directory
/dev/shm(/.*)?    u:object_r:crestron_shared_memory_device:s0
/data/vendor/camera(/.*)?    u:object_r:camera_vendor_data_file:s0
```

Path regex: `(/.*)?` matches dir and all children. Escape dots: `\.`

### property_contexts

```
persist.vendor.umd.    u:object_r:vendor_umd_prop:s0
ro.vendor.confqmaa     u:object_r:vendor_confqmaa:s0 exact bool
```

Trailing `.` = prefix match. No `.` = exact match. `exact` keyword forces exact match.

### service_contexts (AIDL)

```
vendor.qti.data.txpwrservice.ITxPwrService/default    u:object_r:vendor_hal_qms_service:s0
```

### hwservice_contexts (HIDL)

```
vendor.qti.hardware.umd::IUmd    u:object_r:vendor_hal_umd_hwservice:s0
```

### genfs_contexts

```
genfscon sysfs /devices/platform/soc/.../power_supply/battery/capacity  u:object_r:vendor_sysfs_battery_supply:s0
genfscon proc /product/prodID  u:object_r:crestron_prod_info_file:s0
```

**Important**: sysfs paths start from `/devices`, NOT `/sys`. procfs paths start from `/`, NOT `/proc`.

### vndservice_contexts

```
vendor.qti.some_service    u:object_r:vendor_some_service:s0
```

---

## 6. Macros & Permission Templates

### Domain Transition

| Macro | Purpose |
|---|---|
| `init_daemon_domain(domain)` | Auto-transition when init executes domain_exec |
| `domain_auto_trans(src, exec_type, dest)` | Auto domain transition |

### HAL Macros

| Macro | Purpose |
|---|---|
| `hal_server_domain(domain, hal_attr)` | HAL server with binder server perms |
| `hal_client_domain(domain, hal_attr)` | HAL client with binder call perms |
| `hal_attribute_hwservice(hal_attr, hwservice)` | HAL register/find hwservice |
| `hal_attribute_service(hal_attr, service)` | HAL use AIDL service |

### Binder Macros

```te
binder_call(from, to)
binder_use(domain)
vndbinder_use(domain)
hwbinder_use(domain)
```

### Property Macros

```te
get_prop(domain, prop_type)
set_prop(domain, prop_type)
```

### File Access Macros

```te
r_dir_file(domain, type)    # read-only dir + file
rw_dir_file(domain, type)   # read-write dir + file
```

### Network

```te
net_domain(domain)
```

### Common Allow Templates

```te
# Read sysfs
allow my_domain my_sysfs:dir r_dir_perms;
allow my_domain my_sysfs:file r_file_perms;

# Read/write char device
allow my_domain my_device:chr_file rw_file_perms;

# Create data files
allow my_domain my_data:dir create_dir_perms;
allow my_domain my_data:file create_file_perms;

# UDP socket
allow my_domain self:udp_socket create_socket_perms;

# Property
get_prop(my_domain, my_prop)
set_prop(my_domain, my_prop)
```

---

## 7. Real-World Cases

### Case 1: New Vendor HAL Service (HIDL)

1. **device.te**: `type vendor_pcm_device, dev_type;`
2. **property.te**: `vendor_restricted_prop(vendor_umd_prop)`
3. **hwservice.te**: `type vendor_hal_umd_hwservice, hwservice_manager_type, protected_hwservice;`
4. **umdservice.te**:
```te
type vendor_hal_umd_qti, domain;
type vendor_hal_umd_qti_exec, file_type, vendor_file_type, exec_type;
init_daemon_domain(vendor_hal_umd_qti)
hal_server_domain(vendor_hal_umd_qti, vendor_hal_umd)
hal_attribute_hwservice(vendor_hal_umd, vendor_hal_umd_hwservice)
hal_client_domain(vendor_hal_umd_qti, hal_graphics_allocator)
allow vendor_hal_umd_qti video_device:chr_file rw_file_perms;
get_prop(vendor_hal_umd_qti, vendor_umd_prop)
```
5. **file_contexts**: `/vendor/bin/hw/vendor\.qti\.hardware\.umd@1\.0-service    u:object_r:vendor_hal_umd_qti_exec:s0`
6. **property_contexts**: `persist.vendor.umd.    u:object_r:vendor_umd_prop:s0`
7. **hwservice_contexts**: `vendor.qti.hardware.umd::IUmd    u:object_r:vendor_hal_umd_hwservice:s0`

### Case 2: New Native Daemon

1. **xxx.te**:
```te
type crestron_vendor, domain;
type crestron_vendor_exec, file_type, vendor_file_type, exec_type;
init_daemon_domain(crestron_vendor)
binder_call(crestron_vendor, appdomain)
allow crestron_vendor self:capability { dac_read_search net_admin setgid setuid };
set_prop(crestron_vendor, crestron_prop)
```
2. **file_contexts**: `/vendor/bin/crestron_vendor_service    u:object_r:crestron_vendor_exec:s0`

### Case 3: New Device Node

1. **device.te**: `type vendor_cec_device, dev_type;`
2. **file_contexts**: `/dev/cec[0-9]*    u:object_r:vendor_cec_device:s0`
3. **hal_camera.te**: `allow hal_camera_default vendor_cec_device:chr_file rw_file_perms;`

### Case 4: New Vendor Property

1. **property.te**: `vendor_restricted_prop(vendor_umd_prop)`
2. **property_contexts**: `persist.vendor.umd.    u:object_r:vendor_umd_prop:s0`
3. **xxx.te**: `get_prop(vendor_hal_umd_qti, vendor_umd_prop)`

### Case 5: sysfs Access

1. **file.te**: `type vendor_sysfs_hdmi, fs_type, sysfs_type, mlstrustedobject;`
2. **genfs_contexts**: `genfscon sysfs /devices/platform/soc/.../get_hpd_stat    u:object_r:vendor_sysfs_hdmi:s0`
3. **xxx.te**:
```te
allow hal_camera_default vendor_sysfs_hdmi:file r_file_perms;
allow hal_camera_default vendor_sysfs_hdmi:dir r_dir_perms;
```

---

## 8. New Feature Decision Flow

### Checklist by Scenario

**Scenario A: New Vendor HAL**
- [ ] Create xxx.te (domain, exec type, init_daemon_domain, hal_server_domain, binder, hal_attribute_hwservice, hal_client_domain, allow rules)
- [ ] file_contexts (executable label)
- [ ] hwservice_contexts or service_contexts
- [ ] hwservice.te if new hwservice type
- [ ] property.te + property_contexts if new property
- [ ] device.te + file_contexts if new device node

**Scenario B: New Native Daemon**
- [ ] Create xxx.te (domain, exec type, init_daemon_domain, allow rules)
- [ ] file_contexts (executable label)

**Scenario C: Existing Process Needs New Permissions**
- [ ] Identify domain via `ps -Z`
- [ ] Add allow rules to the domain's .te file
- [ ] Label target resource if unlabeled

**Scenario D: New Data Directory**
- [ ] file.te: `type xxx_data_file, file_type, data_file_type;`
- [ ] file_contexts: path label
- [ ] init.xxx.rc: `mkdir` with proper ownership
- [ ] xxx.te: allow dir + file operations

---

## 9. Debug Methods

### View AVC Denials

```bash
adb shell dmesg | grep "avc: denied"
adb logcat | grep "avc: denied"
```

### Check Security Contexts

```bash
adb shell ps -eZ | grep <process>         # process domain
adb shell ls -Z /dev/video0               # file label
adb shell ls -Zd /data/vendor/camera      # dir label
adb shell getprop -Z persist.vendor.xxx   # property label
```

### Permissive Mode (debug only)

```bash
adb shell setenforce 0                    # global permissive
# Or in .te: permissive vendor_hal_xxx;   # per-domain (REMOVE before release!)
```

### Verify Labels

```bash
adb shell restorecon -Rv /vendor/bin/hw/
adb shell cat /vendor/etc/selinux/vendor_file_contexts | grep <name>
```

### Kernel Log Comparison

```bash
# 1. Collect enforcing log
# 2. setenforce 0
# 3. Reproduce issue - if gone, confirmed SELinux problem
# 4. Collect all denied logs in permissive mode
```

---

## 10. Common Errors & Solutions

| Error | Cause | Fix |
|---|---|---|
| `neverallow check failed` | AOSP neverallow violated | Reassign type or move file to correct partition |
| `type xxx is not defined` | Undeclared type | Add `type` declaration or check public/ exports |
| Label not applied | file_contexts path regex wrong | Fix regex (escape `.`), run `restorecon` |
| `Service does not have SELinux domain` | Missing init_daemon_domain or file_contexts | Add exec label + init_daemon_domain macro |
| Property set denied to default_prop | Property not in property_contexts | Add property_contexts entry + property type |
| Service register denied | Missing service_contexts mapping | Add to service/hwservice/vndservice_contexts |

---

## 11. Compilation & Verification

### Incremental Compile

```bash
make vendor_sepolicy.cil -j$(nproc)    # vendor only
make selinux_policy -j$(nproc)         # all (with compat check)
```

### Verification Checklist

- [ ] make passes (no neverallow errors)
- [ ] Device boots normally
- [ ] Process runs in correct SELinux domain (`ps -eZ`)
- [ ] File/device/property labels are correct
- [ ] Feature works in Enforcing mode
- [ ] No new avc denied in dmesg/logcat
- [ ] No unnecessary broad permissions
- [ ] No `permissive` declarations left

---

## 12. Best Practices

1. **Minimal privilege**: Grant only needed permissions to specific types
2. **Use typeattribute**: Inherit via attribute instead of copying allow rules
3. **Vendor naming**: Prefix vendor types with `vendor_`
4. **No permissive in release**: Remove all `permissive xxx;` before production
5. **Organize by file**: Type definitions in `device.te`/`file.te`/`property.te`/`hwservice.te`; process rules in `<process>.te`
6. **Treble compliance**: Vendor policy cannot reference system private types; use vndbinder for vendor-to-vendor IPC
7. **Copyright headers**: Match the existing style in the target directory

## Appendix: Qualcomm-Specific Types & Attributes

| Type/Attribute | Purpose |
|---|---|
| `vendor_restricted_prop()` | Qualcomm restricted vendor property macro |
| `vendor_file_type` | Vendor partition file attribute |
| `vendor_data_file_type` | Vendor data file attribute |
| `vendor_property_type` | Vendor property attribute |
| `hal_server_domain_bypass()` | HAL server bypassing hwbinder |
