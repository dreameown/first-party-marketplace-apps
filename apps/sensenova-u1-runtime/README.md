# SenseNova-U1 Runtime

This module packages SenseNova-U1 as an optional NAS-local Docker runtime.

- Models stay on the host under the NAS AI model root.
- The container receives models as a read-only bind mount.
- Runtime output stays in the NAS AI workspace.
- Runtime config, task state, and logs stay under the NAS local state root.
- The service exposes Unix-socket HTTP only at `/run/nas/sensenova-u1/runtime.sock`.
- Task and model states are integer enums.
- The core NAS installer stages this package under `/opt/nas-stack/app-installers/sensenova-u1-runtime`.
- The app-store install action copies the runtime to `/opt/nas-stack/apps/sensenova-u1-runtime` and then starts the service.

## Host Asset Layout

```text
<NAS_AI_MODEL_ROOT_HOST>/system/sensenova-u1/
  base/
  gguf/SenseNova-U1-8B-MoT-8step-Q4_K_S.gguf
  runtime-source/SenseNova-U1/
```

```text
<NAS_STATE_DIR>/apps/sensenova-u1-runtime/
  config/runtime.json
  tasks/tasks.sqlite
  model-status.json
  model-download-request.json
  logs/
```

```text
<NAS_AI_WORKSPACE_ROOT_HOST>/gpu/
  outputs/
```

## Installer Mode

```bash
sudo /opt/nas-stack/app-installers/sensenova-u1-runtime/scripts/install-app.sh
```

If assets are missing, startup writes `model-download-request.json` and exits with code `20`.
The app installer records that as integer install status `3` instead of failing the app install.

Status codes written to `/var/lib/nas/app-installers/sensenova-u1-runtime/install-state.json`:

```text
0 uninstalled
1 installing
2 staged
3 model/runtime assets pending
4 failed
5 running
```

Manual uninstall:

```bash
sudo /opt/nas-stack/apps/sensenova-u1-runtime/scripts/uninstall-app.sh --remove-app-root
```

## Runtime Image Layers

The runtime image is split into reusable Docker layers:

```text
nas-ai-rocm-base:rocm-7.2.1-python3.12.13
nas-ai-torch-rocm:torch2.9.1-rocm7.2.1-python3.12.13
nas-ai-sensenova-u1-runtime:202606.31
```

Install-time image resolution order:

```text
docker image inspect
docker load images/<image>.tar
docker pull <registry>/<image>
docker build, only when SENSENOVA_U1_ALLOW_IMAGE_BUILD=1
```

Build and export the layered images for an offline package:

```bash
SENSENOVA_U1_IMAGE_OUT_DIR=./images \
  ./scripts/build-runtime-images.sh
```
