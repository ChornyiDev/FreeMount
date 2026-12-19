---
description: Update "Get Started" Developer Onboarding Guide
---

# Workflow: Update "Get Started" Guide (/get-started)

**Trigger:** User command `/get-started` or when preparing for open-source release / new contributor onboarding.
**Goal:** Ensure `README.md` and `docs/project/` allow a new developer to set up and run FreeMount on a fresh Mac.

## Steps

1.  **Environment & Dependency Scan:**
    * Verify minimum macOS version (macOS 14+ Sonoma).
    * Check external system dependencies:
      - `rclone` (`brew install rclone`)
      - `fuse-t` (`brew install fuse-t`)
      - Xcode 15+ or Swift 5.10+ command-line tools.
    * Check required code signing / local entitlements.

2.  **Documentation Update Loop:**

    * **Target:** `README.md` / `docs/tech-stack/`
        * *Action:* Verify prerequisite tool versions and installation commands.

    * **Target:** `user_tasks.md`
        * *Action:* Ensure any prerequisite user steps (e.g. installing Homebrew packages, enabling Accessibility / App permissions) are clearly described.

    * **Target:** Setup instructions:
        * *Action:* Write foolproof step-by-step instructions:
            1. Clone repository: `git clone https://github.com/.../FreeMount.git`
            2. Install dependencies: `brew install rclone fuse-t`
            3. Open project in Xcode or run `swift build`
            4. Run application target.

3.  **Validation:**
    * Simulate a fresh developer setup. Confirm onboarding steps are in sync with the current codebase.
