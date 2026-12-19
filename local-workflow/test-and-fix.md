---
description: Auto-Test & Fix for Swift/macOS
---

# Workflow: Auto-Test & Fix (/test-and-fix)

**Trigger:** User command `/test-and-fix` after modifying Swift/macOS code.
**Goal:** Detect compiler errors, lint violations, and test failures, attempt fixes, and verify results.

## Process "The Debugging Ladder"

1.  **Static Analysis & Formatting:**
    * Run `swiftlint` (or `swift format --lint` if configured).
    * If formatting or lint errors exist -> Fix them immediately.

2.  **Compilation & Build Verification:**
    * Run `swift build` (or `xcodebuild -scheme FreeMount -destination "platform=macOS" build`).
    * If build errors exist -> Analyze compiler diagnostics.

3.  **Unit/Integration Testing:**
    * Run `swift test` (or `xcodebuild -scheme FreeMount -destination "platform=macOS" test`).
    * If tests fail -> Analyze failure assertion and stack trace.

4.  **Remediation Loop (The Fix):**
    * **Counter:** Track fix attempts. **Limit = 3 iterations.**
    * If a bug is found:
        1.  **Read:** Analyze the file causing the error.
        2.  **Plan:** Propose a minimal, safe fix.
        3.  **Apply:** Edit the code.
        4.  **Retry:** Go back to Step 1.

5.  **The "Stuck" Protocol (Critical):**
    * **IF** the same error persists after 3 iterations OR compiler diagnostics cascade into wider failures:
    * **STOP IMMEDIATELY.** Do not attempt a 4th fix.
    * **Report to User:**
        * "I am stuck in a fix loop. The error is: [Error Details]."
        * "I have tried: [List attempts]."
        * "Please advise: Should I revert changes, try a different approach, or ignore this for now?"

6.  **Final Report:**
    * Summarize what was tested, errors resolved, and confirmation that the build/tests pass.
