---
name: sensenova-u1-nas
description: Use the NAS-local SenseNova-U1 runtime for image generation, image editing, VQA, and image task status. This skill calls the registered NAS runtime over Unix socket and never downloads models or runs GPU setup itself.
category: media
version: 1.0.0
trigger_keywords:
  - sensenova-u1
  - sensenova u1
  - local image generation
  - 本地生图
  - 修图
  - 改图
  - 图片编辑
  - 信息图
requires:
  - curl
tags:
  - image
  - sensenova
  - nas
  - local
user-invocable: true
---

# SenseNova-U1 NAS Runtime

Use this skill only as a thin client for the NAS service:

- service name: `sensenova-u1-runtime`
- default socket: `/run/nas/sensenova-u1/runtime.sock`

Do not download models, set GPU variables, or call Python inference scripts from this skill. The Docker runtime owns execution; NAS model assets own model files.

## API

Health:

```bash
curl --unix-socket /run/nas/sensenova-u1/runtime.sock http://unix/health
```

Generate image:

```bash
curl --unix-socket /run/nas/sensenova-u1/runtime.sock \
  -H 'Content-Type: application/json' \
  -d '{"prompt":"A precise technical infographic about NAS-local AI image generation","width":1536,"height":2720}' \
  http://unix/v1/images/generations
```

Edit image:

```bash
curl --unix-socket /run/nas/sensenova-u1/runtime.sock \
  -H 'Content-Type: application/json' \
  -d '{"prompt":"Make the image cleaner and more product-like","input_image":"/workspace/input.png"}' \
  http://unix/v1/images/edits
```

Check task:

```bash
curl --unix-socket /run/nas/sensenova-u1/runtime.sock \
  -H 'Content-Type: application/json' \
  -d '{"task_id":"sn-20260603-120000-abcdef"}' \
  http://unix/v1/tasks
```

## Status Enums

Task status:

- `0`: queued
- `1`: running
- `2`: succeeded
- `3`: failed
- `4`: timeout
- `5`: cancelled

Model status:

- `0`: missing
- `1`: downloading
- `2`: verifying
- `3`: ready
- `4`: failed
- `5`: disabled
