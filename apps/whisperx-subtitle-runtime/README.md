# WhisperX Subtitle Runtime

WhisperX Subtitle Runtime is a first-party marketplace app for extracting precise subtitles from large video files.

Pipeline:

1. Download an authorized video URL into the app private workspace.
2. Extract 16 kHz mono audio with the system Jellyfin ffmpeg binary.
3. Transcribe with `faster-whisper` using `large-v3-turbo` by default.
4. Calibrate timestamps with WhisperX alignment when enabled.
5. Resegment subtitles by punctuation, length, and pause boundaries.
6. Emit SRT, VTT, and JSON artifacts.

The runtime does not mount user data directories. NexusGen should pass a short-lived file-gateway download URL in `source.url`; generated artifacts stay inside the app workspace until the caller imports them through the file-gateway controlled write path.

Runtime path contract:

- `/state`: task SQLite and runtime state only.
- `/models`: faster-whisper and WhisperX model cache only.
- `/workspace`: task inputs, extracted audio, generated subtitles, and `index_manifest.json`.
- `/usr/lib/jellyfin-ffmpeg/ffmpeg`: system Jellyfin ffmpeg binary mounted read-only by the installer.

Every completed task writes `outputs/index_manifest.json` next to the SRT/VTT/JSON subtitle artifacts. Index modules should mount the host workspace root read-only and ingest that manifest instead of recursively indexing arbitrary runtime scratch files.

With the current generic Docker installer, `state:/state`, `workspace:/workspace`, and `models:/models` are resolved under the app private state root. A production installer that needs shared model storage or direct index-module mounts must resolve `/models` from `NAS_AI_MODEL_ROOT_HOST` and `/workspace` from `NAS_DOCKER_WORKSPACE_ROOT`; do not place `/state` on SeaweedFS/FUSE.
