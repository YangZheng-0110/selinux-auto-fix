# SELinux Fix Report Template

Use this template to generate `SELinux_Fix_Report.md` after a successful fix.

---

```markdown
# SELinux Fix Verification Report

## 1. Scenario Description
<User's original scenario description>

## 2. AVC Denial Summary
| # | Source Domain | Target Type | Class | Permissions | Count |
|---|---|---|---|---|---|
| 1 | ... | ... | ... | ... | ... |

## 3. Analysis Conclusion
<Semantic analysis results: resource ownership, domain classification, access relationship>

## 4. Modifications

### 4.1 New Types
- `<type_name>`: <purpose>

### 4.2 New Context Entries
- `file_contexts`: `<path>` → `<type>`
- `property_contexts`: `<prefix>` → `<type>`
- `genfs_contexts`: `<path>` → `<type>`

### 4.3 Allow Rules (new/modified)
- `allow <domain> <type>:<class> { <perms> };`

### 4.4 Macros Used
- `<macro_name>(<args>)`: <explanation>

## 5. Compilation Record
- Compile attempts: <N>
- Errors encountered: <list if any>
- Error fixes applied: <list if any>

## 6. Device Verification
- Verification rounds: <N>
- SELinux mode: Enforcing
- New AVC denials: None
- Functional verification: Pass

## 7. Modified File List
| File | Operation |
|---|---|
| `<path>` | New / Modified |

## 8. Patch File
`0001-sepolicy-fix-<scenario>.patch`

## 9. Commit Message
```
sepolicy: fix <domain> avc denials for <scenario>

Problem:
  <issue description>

Root Cause:
  <SELinux denial cause>

Solution:
  - <modification 1>
  - <modification 2>

Test: verified on device <device>, no new avc denials
Bug: N/A
Change-Id: I<auto>
```
```
