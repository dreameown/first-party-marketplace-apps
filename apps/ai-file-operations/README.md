# AI File Operations

`ai.file-operations` publishes NexusGen built-in user file tools through the app marketplace.

This app has no Docker runtime, no installer scripts, and no private workspace. Installing it only enables app-store governance metadata for existing in-process tools. Actual execution remains inside NexusGen and continues to use:

- the current authenticated NexusGen user;
- NAS file permissions and ACL checks;
- file-gateway for user file mutations and storage events;
- normal tool confirmation for destructive operations.

Do not add direct filesystem reads or writes to this app. New file operations should first be implemented as reusable built-in tools, then declared here as `builtin_capability` capabilities with the minimum required permissions.
