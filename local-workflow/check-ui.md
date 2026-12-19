---
description: UI & macOS Human Interface Guidelines Consistency Check
---

# Workflow: UI Consistency Check (/check-ui)

**Trigger:** User command `/check-ui` or after significant SwiftUI view changes.
**Context:** Verifies user interface adherence to macOS Human Interface Guidelines and `docs/design/design_system.md`.

## Steps

1.  **Preparation:**
    * Read `docs/design/design_system.md` to load typography, spacing, material, and status color tokens into context.

2.  **SwiftUI Component Inspection:**
    * **MenuBarExtra:** Verify compact layout, responsive item states, SF Symbol consistency, and appropriate click/right-click actions.
    * **Settings & Dashboard:** Verify window minimum frame size, standard spacing (`16` or `20` padding), navigation split view / tab layout, and keyboard shortcuts (`⌘,`, `⌘W`).
    * **Dynamic Modes:** Verify contrast in both macOS Dark Mode and Light Mode. Check that semantic colors (`.primary`, `.secondary`, `.accentColor`) are used rather than hardcoded hex colors.

3.  **Reporting:**
    * If issues found: List as "UI / HIG Violations" with recommended SwiftUI code changes.
    * If compliant: Mark as "Design Verified".

**Agent Note:** Do not auto-refactor UI aesthetics without user alignment.
