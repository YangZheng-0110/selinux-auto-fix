# SELinux Auto-Fix Skill

高通 (Qualcomm) Android 平台 SELinux AVC denial 自动分析与修复 Cursor Skill。

## 概述

当你在开发高通 Android 系统时遇到 SELinux 权限拒绝问题，此 Skill 帮助 AI 自动完成从日志分析到 patch 生成的全流程修复。

### 能力范围

- 解析 `avc: denied` 日志并自动去重合并
- 语义分析资源归属，判断是否需要新增 SELinux type
- 生成最小权限的 allow 规则，优先使用宏替代
- 自动定位高通 sepolicy 源码目录并修改对应文件
- 增量编译 sepolicy，自动修复编译错误
- 推送策略到设备并验证
- 生成符合 Gerrit 规范的 git patch 和验证报告

### 不适用场景

- PCB Layout Review / 硬件仿真
- 非 SELinux 的 Android 权限问题（如 DAC 权限）
- Linux 内核模块开发
- 非 Qualcomm 平台的特殊 sepolicy 结构

## 目录结构

```
selinux-auto-fix/
├── SKILL.md                              # 主指令文件 (486 行)
├── README.md                             # 本文件
├── scripts/                              # 工具脚本
│   ├── parse_avc.py                      # AVC 日志解析与去重
│   ├── compile_check.sh                  # sepolicy 编译与错误解析
│   ├── push_and_verify.sh                # 策略推送到设备
│   ├── collect_verify.sh                 # 设备端验证日志收集
│   └── generate_patch.sh                 # Git patch 生成
└── references/                           # 参考文档 (按需加载)
    ├── qualcomm_selinux_guide.md         # 高通 SELinux 完整知识库
    ├── step_details.md                   # 步骤详细操作参考
    └── report_template.md                # 验证报告模板
```

## 工作流程

```
Step 0: 收集输入（Lunch Target、源码路径、AVC日志、场景描述）
  ↓
Step 1: 运行 parse_avc.py 解析日志 → 结构化 JSON
  ↓
Step 2: 语义分析（判断新 type、contexts 文件、vendor/system 归属）
  ↓
Step 3: 生成规则 + neverallow 预检 → ★ CP-1 用户确认
  ↓
Step 4: 在源码树中定位 .te 和 *_contexts 文件
  ↓
Step 5: 修改 sepolicy 源文件
  ↓
Step 6: 运行 compile_check.sh 编译
  ↓  ← 失败则进入 Step 7 循环（最多 5 次，第 3 次 ★ CP-2 用户介入）
Step 7: 自动修复编译错误
  ↓
Step 8: 运行 push_and_verify.sh 推送到设备
  ↓
Step 9: 运行 collect_verify.sh 验证
  ↓  ← 有新 AVC 则回到 Step 1（最多 3 轮）
Step 10: 运行 generate_patch.sh 生成 Patch + 报告
```

### 人工确认点

| 确认点 | 触发时机 | 内容 |
|---|---|---|
| **CP-1** | Step 3 完成后 | 新增 type、contexts 条目、allow 规则、neverallow 预检结果 |
| **CP-2** | Step 7 第 3 次编译失败 | 历次错误和修复尝试记录，请求用户指导 |

## 脚本说明

### parse_avc.py

解析 SELinux AVC 拒绝日志，自动去重合并，生成结构化 JSON 输出。

```bash
# 从文件解析
python3 scripts/parse_avc.py /path/to/logfile.txt

# 从 stdin 解析
echo "<log text>" | python3 scripts/parse_avc.py -

# 从字符串解析
python3 scripts/parse_avc.py --text "<log text>"
```

**输出**：JSON 格式，包含去重记录、建议的 allow 规则、宏建议、资源分类等。

### compile_check.sh

执行 sepolicy 增量编译，解析编译输出中的错误。

```bash
bash scripts/compile_check.sh /path/to/android/source taro-userdebug
```

**输出**：JSON 格式，包含编译状态、分类后的错误列表（neverallow/syntax/duplicate/unknown_type）和修复提示。

### push_and_verify.sh

将编译产物推送到目标设备，设置 Enforcing 模式，清空旧日志。

```bash
bash scripts/push_and_verify.sh /path/to/out/target/product/taro [serial]
```

### collect_verify.sh

在用户触发场景后收集设备日志，检查是否有新的 AVC 拒绝。

```bash
bash scripts/collect_verify.sh [serial]
```

**输出**：JSON 格式，`status` 为 `pass`（无新 AVC）或 `new_avc_found`（有新拒绝，需要额外修复）。

### generate_patch.sh

将所有 sepolicy 修改提交为 git commit，生成 `.patch` 文件。

```bash
bash scripts/generate_patch.sh /path/to/android/source "camera-save-photo" [bug_id]
```

## 参考文档

| 文件 | 内容 | 加载时机 |
|---|---|---|
| `qualcomm_selinux_guide.md` | 高通 SELinux 目录结构、Type/Context 定义、宏参考、实战案例、调试方法、常见错误 | Step 2/3/4 需要深入知识时 |
| `step_details.md` | Step 2/5/7 的详细操作查表（类型属性选择、contexts 格式、错误修复步骤） | 对应 Step 需要详细指导时 |
| `report_template.md` | SELinux 修复验证报告的 Markdown 模板 | Step 10 生成报告时 |

## 环境要求

| 要求 | 说明 |
|---|---|
| Android 源码 | 完整源码树，且已至少成功全编译一次 |
| Build 环境 | `source build/envsetup.sh && lunch <target>` 可正常执行 |
| adb | 已安装且可用，设备已连接 |
| 设备权限 | 支持 `adb root`，已执行 `adb disable-verity` 并重启 |
| Python 3 | 运行 parse_avc.py 需要 |
| Bash | 运行 shell 脚本需要 |
| Git | 源码目录中已初始化 git |

## 存储位置

此 Skill 安装在 `~/.cursor/skills/selinux-auto-fix/`（个人级），在所有 Cursor 项目中可用。

## 触发方式

当你在 Cursor 中提到以下关键词时，AI 会自动加载此 Skill：

- `SELinux`、`selinux`
- `avc denied`、`avc: denied`
- `sepolicy`、`.te 文件`
- `file_contexts`、`property_contexts`
- `neverallow`
- "修复 SELinux 问题"、"解 selinux"

## 使用示例

```
请帮我修复以下 SELinux 问题：

【场景描述】
打开相机应用后，拍照无法保存到 /data/vendor/camera/ 目录，应用闪退。

【日志】
avc: denied { write } for pid=1234 comm="camera_hal" name="camera" dev="sda17" ino=5678 scontext=u:r:hal_camera_default:s0 tcontext=u:object_r:vendor_data_file:s0 tclass=dir permissive=0
avc: denied { create } for pid=1234 comm="camera_hal" name="photo.jpg" scontext=u:r:hal_camera_default:s0 tcontext=u:object_r:vendor_data_file:s0 tclass=file permissive=0

【源码路径】
/home/user/android/r0

请完成从日志分析到设备验证的全流程修复。
```

AI 会先询问 Lunch Target，然后逐步执行 10 步工作流，在关键节点请求人工确认。

## 设计原则

1. **脚本处理确定性任务**：日志解析、编译错误分类、设备推送等机械操作由脚本完成，减少模型出错概率
2. **渐进式信息加载**：SKILL.md 保持精简(<500行)，详细知识按需从 references/ 加载
3. **明确的判断流程**：每步都有清晰的"如果-那么"决策树，降低模型理解门槛
4. **人工确认兜底**：关键节点（规则确认 CP-1、编译失败 CP-2）强制人工介入
5. **循环有上限**：编译最多重试 5 次，验证最多迭代 3 轮，防止无限循环
