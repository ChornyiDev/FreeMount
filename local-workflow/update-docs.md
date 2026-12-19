---
description: Documentation Synchronization for FreeMount
---

# Workflow: Documentation Synchronization (/update-docs)

**Trigger:** User command `/update-docs`.
**Goal:** Keep `docs/` and `README.md` as the Living Single Source of Truth for FreeMount.

## Decision Logic (Router)

1.  **Analyze Recent Changes:**
    * Look at Git diff or recently touched files.
    * *Question:* What layer of FreeMount was modified?

2.  **Targeted Updates (Map):**

    * **IF Rclone RC API / commands changed:**
        * -> Update `docs/rclone/CONTEXT.md` and related docs.
        * *Task:* Document newly supported flags, VFS parameters, or JSON-RPC endpoints.

    * **IF New Cloud Provider / Remote type added (e.g. S3, WebDAV):**
        * -> Update `docs/integrations/CONTEXT.md` and `README.md`.
        * *Task:* Detail required credentials, config parameters, and mount options.

    * **IF Dependencies / Swift Packages modified (`Package.swift`):**
        * -> Update `docs/tech-stack/libraries.md`.
        * *Task:* Document package, version, and reason for adoption.

    * **IF Project structure or module layout changed:**
        * -> Update `docs/tech-stack/project_structure.md`.

    * **IF Security / Keychain handling modified:**
        * -> Update `docs/security/CONTEXT.md`.

3.  **Execution:**
    * Edit Markdown files directly.
    * **Constraint:** Do not delete existing valid information. Append new details and deprecate obsolete parts.

4.  **Final Output:**
    * List all updated documentation files for user review.
