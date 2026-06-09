# Jackett Runtime

First-party Marketplace app that runs Jackett and exposes torrent search through the NexusGen capability registry.

## Layout

- `internal/jackettapi`: Jackett JSON API client
- `internal/search`: search request/response and bubble mapping
- `internal/runtime`: Unix HTTP adapter server
- `scripts/write_runtime_layout.py`: writes adapter config, Jackett config, and compose layout
- `scripts/render_compose.py`: renders `generated/docker-compose.yml` from layout JSON
- `manifests/app-store.json`: store manifest and capability declarations

## Configuration

All runtime settings live in JSON files:

- `config/install.defaults.json`: install paths, image names, ports
- `var/lib/nas/apps/jackett-runtime/adapter/runtime.json`: adapter runtime config
- `var/lib/nas/apps/jackett-runtime/layout.json`: generated compose layout

Programs read config files only. They do not read environment variables.

## Build

```bash
./scripts/build-app.sh jackett-runtime
```

## Capabilities

- `jackett-search` → `torrent.search`
- `jackett-status` → `torrent.runtime.status`

Search results return a bubble payload for chat rendering:

```json
{
  "bubble": {
    "templateId": "bt-search.results.v1",
    "templateVersion": 1,
    "data": {
      "query": "ubuntu",
      "total": 3,
      "items": []
    }
  },
  "modelSummary": "通过 Jackett 找到 3 条 BT 资源。"
}
```
