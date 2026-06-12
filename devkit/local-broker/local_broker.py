#!/usr/bin/env python3
from __future__ import annotations

import argparse
import base64
import json
import shutil
import time
import uuid
from dataclasses import dataclass
from enum import IntEnum
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.parse import urlparse
from urllib.request import Request, urlopen


class EnvironmentMode(IntEnum):
    LOCAL_SIMULATOR = 1
    DEVICE_STAGING = 2
    RELEASE_PRODUCTION = 3


class SourceType(IntEnum):
    WORKSPACE_FILE = 1
    REMOTE_URL = 2
    INLINE_PAYLOAD = 3


class InvocationMode(IntEnum):
    SYNC = 1
    ASYNC = 2


class ProviderKind(IntEnum):
    FIXTURE = 1
    LOCAL_HTTP = 2
    UNAVAILABLE = 3


class Availability(IntEnum):
    AVAILABLE = 1
    UNAVAILABLE = 2


class JobStatus(IntEnum):
    QUEUED = 1
    RUNNING = 2
    SUCCEEDED = 3
    FAILED = 4
    CANCELLED = 5


class ErrorCode(IntEnum):
    BAD_REQUEST = 1001
    UNAUTHORIZED = 1002
    FORBIDDEN = 1003
    NOT_FOUND = 1004
    PROVIDER_UNAVAILABLE = 1005
    PAYLOAD_TOO_LARGE = 1006
    UPSTREAM_ERROR = 1007


@dataclass(frozen=True)
class ServerConfig:
    config_path: Path
    root: Path
    host: str
    port: int
    app_id: str
    runtime_install_id: str
    token: str
    manifest_path: Path | None
    file_root: Path
    artifact_root: Path
    workspace_root: Path | None
    max_artifact_bytes: int
    permissions: set[str]
    file_map: dict[str, dict[str, Any]]
    capabilities: dict[str, dict[str, Any]]


class LocalBrokerState:
    def __init__(self, config: ServerConfig) -> None:
        self.config = config
        self.jobs: dict[str, dict[str, Any]] = {}
        self.artifacts: dict[str, dict[str, Any]] = {}
        self.manifest = self._load_manifest()

    def _load_manifest(self) -> dict[str, Any]:
        if self.config.manifest_path is None:
            return {}
        if not self.config.manifest_path.exists():
            raise FileNotFoundError(f"manifestPath not found: {self.config.manifest_path}")
        with self.config.manifest_path.open("r", encoding="utf-8") as f:
            payload = json.load(f)
        if not isinstance(payload, dict):
            raise ValueError("manifestPath must contain a JSON object")
        return payload


def resolve_config_path(base: Path, value: str) -> Path:
    path = Path(value).expanduser()
    if not path.is_absolute():
        path = base / path
    return path.resolve()


def load_config(path: Path) -> ServerConfig:
    with path.open("r", encoding="utf-8") as f:
        raw = json.load(f)
    if not isinstance(raw, dict):
        raise ValueError("config must be a JSON object")
    if int(raw.get("schemaVersion", 0)) != 1:
        raise ValueError("schemaVersion must be 1")
    if int(raw.get("mode", 0)) != int(EnvironmentMode.LOCAL_SIMULATOR):
        raise ValueError("local broker only accepts mode=1")

    base = path.parent.resolve()
    broker = raw.get("broker")
    fixtures = raw.get("fixtures")
    if not isinstance(broker, dict) or not isinstance(fixtures, dict):
        raise ValueError("config requires broker and fixtures objects")

    file_root = resolve_config_path(base, str(fixtures["fileRoot"]))
    artifact_root = resolve_config_path(base, str(fixtures["artifactRoot"]))
    workspace_value = fixtures.get("workspaceRoot")
    workspace_root = resolve_config_path(base, str(workspace_value)) if workspace_value else None

    user = raw.get("user") if isinstance(raw.get("user"), dict) else {}
    permissions = set()
    for value in user.get("permissions", []):
        if isinstance(value, str) and value.strip():
            permissions.add(value.strip())

    file_map = fixtures.get("files")
    if not isinstance(file_map, dict):
        raise ValueError("fixtures.files must explicitly map fileRef ids to paths")

    capabilities = raw.get("capabilities", {})
    if not isinstance(capabilities, dict):
        raise ValueError("capabilities must be an object")

    manifest_path = None
    if raw.get("manifestPath"):
        manifest_path = resolve_config_path(base, str(raw["manifestPath"]))

    return ServerConfig(
        config_path=path.resolve(),
        root=base,
        host=str(broker.get("host", "127.0.0.1")),
        port=int(broker.get("port", 39080)),
        app_id=str(raw.get("appId", "")),
        runtime_install_id=str(raw.get("runtimeInstallId") or raw.get("appId") or ""),
        token=str(broker.get("token", "")),
        manifest_path=manifest_path,
        file_root=file_root,
        artifact_root=artifact_root,
        workspace_root=workspace_root,
        max_artifact_bytes=int(fixtures.get("maxArtifactBytes", 32 * 1024 * 1024)),
        permissions=permissions,
        file_map=file_map,
        capabilities=capabilities,
    )


def json_bytes(payload: Any) -> bytes:
    return json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def now_ms() -> int:
    return int(time.time() * 1000)


def is_relative_to(child: Path, parent: Path) -> bool:
    try:
        child.resolve().relative_to(parent.resolve())
        return True
    except ValueError:
        return False


class LocalBrokerHandler(BaseHTTPRequestHandler):
    server_version = "MarketplaceLocalBroker/1"

    @property
    def state(self) -> LocalBrokerState:
        return self.server.state  # type: ignore[attr-defined]

    def log_message(self, fmt: str, *args: Any) -> None:
        print(f"[local-broker] {self.address_string()} {fmt % args}", flush=True)

    def do_GET(self) -> None:
        if self.path_only() == "/healthz":
            self.send_json(HTTPStatus.OK, {"status": 1, "mode": int(EnvironmentMode.LOCAL_SIMULATOR)})
            return
        if not self.authorized():
            return
        parts = self.path_parts()
        if len(parts) == 3 and parts[:2] == ["v1", "jobs"]:
            self.handle_get_job(parts[2])
            return
        if len(parts) == 4 and parts[:3] == ["api", "generated-artifacts", "download"]:
            self.handle_download_artifact(parts[3])
            return
        if len(parts) == 5 and parts[:3] == ["api", "capabilities", "-"] and parts[3] == "runtime-access":
            self.handle_runtime_access(parts[4])
            return
        self.send_error_json(HTTPStatus.NOT_FOUND, ErrorCode.NOT_FOUND, "endpoint not found")

    def do_POST(self) -> None:
        if not self.authorized():
            return
        parts = self.path_parts()
        if parts == ["v1", "files", "read"]:
            self.handle_file_read()
            return
        if parts == ["v1", "artifacts", "create"]:
            self.handle_artifact_create()
            return
        if parts == ["v1", "capabilities", "invoke"]:
            self.handle_capability_invoke()
            return
        if len(parts) == 7 and parts[:3] == ["api", "capabilities", "-"] and parts[3] == "runtime-access" and parts[6] == "invoke":
            self.handle_runtime_invoke(parts[4], parts[5])
            return
        if len(parts) == 3 and parts[:2] == ["api", "mcp"]:
            self.handle_mcp(parts[2])
            return
        self.send_error_json(HTTPStatus.NOT_FOUND, ErrorCode.NOT_FOUND, "endpoint not found")

    def path_only(self) -> str:
        return urlparse(self.path).path

    def path_parts(self) -> list[str]:
        return [part for part in self.path_only().split("/") if part]

    def authorized(self) -> bool:
        expected = self.state.config.token
        if not expected:
            return True
        got = self.headers.get("Authorization", "")
        if got == f"Bearer {expected}":
            return True
        self.send_error_json(HTTPStatus.UNAUTHORIZED, ErrorCode.UNAUTHORIZED, "invalid bearer token")
        return False

    def read_json(self) -> dict[str, Any] | None:
        size = int(self.headers.get("Content-Length", "0"))
        if size <= 0:
            return {}
        raw = self.rfile.read(size)
        try:
            payload = json.loads(raw.decode("utf-8"))
        except json.JSONDecodeError:
            self.send_error_json(HTTPStatus.BAD_REQUEST, ErrorCode.BAD_REQUEST, "invalid json")
            return None
        if not isinstance(payload, dict):
            self.send_error_json(HTTPStatus.BAD_REQUEST, ErrorCode.BAD_REQUEST, "json body must be an object")
            return None
        return payload

    def send_json(self, status: HTTPStatus, payload: Any) -> None:
        raw = json_bytes(payload)
        self.send_response(int(status))
        self.send_header("content-type", "application/json; charset=utf-8")
        self.send_header("content-length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def send_error_json(self, status: HTTPStatus, code: ErrorCode, message: str) -> None:
        self.send_json(status, {"error": {"code": int(code), "message": message}})

    def require_permission(self, permission: str) -> bool:
        if permission in self.state.config.permissions:
            return True
        self.send_error_json(HTTPStatus.FORBIDDEN, ErrorCode.FORBIDDEN, f"missing permission: {permission}")
        return False

    def handle_file_read(self) -> None:
        if not self.require_permission("file_read"):
            return
        payload = self.read_json()
        if payload is None:
            return
        file_ref = payload.get("fileRef")
        if not isinstance(file_ref, dict) or not isinstance(file_ref.get("id"), str):
            self.send_error_json(HTTPStatus.BAD_REQUEST, ErrorCode.BAD_REQUEST, "fileRef.id is required")
            return
        file_id = file_ref["id"]
        entry = self.state.config.file_map.get(file_id)
        if not isinstance(entry, dict) or not isinstance(entry.get("path"), str):
            self.send_error_json(HTTPStatus.NOT_FOUND, ErrorCode.NOT_FOUND, "fileRef not registered in fixtures.files")
            return
        path = (self.state.config.file_root / entry["path"]).resolve()
        if not is_relative_to(path, self.state.config.file_root) or not path.is_file():
            self.send_error_json(HTTPStatus.NOT_FOUND, ErrorCode.NOT_FOUND, "fixture file not found")
            return
        raw = path.read_bytes()
        range_payload = payload.get("range") if isinstance(payload.get("range"), dict) else {}
        offset = int(range_payload.get("offset", 0))
        limit = int(range_payload.get("limit", len(raw)))
        if offset < 0 or limit < 0:
            self.send_error_json(HTTPStatus.BAD_REQUEST, ErrorCode.BAD_REQUEST, "range offset and limit must be non-negative")
            return
        chunk = raw[offset:offset + limit]
        self.send_json(HTTPStatus.OK, {
            "file": {
                "id": file_id,
                "name": entry.get("name") or path.name,
                "mimeType": entry.get("mimeType") or "application/octet-stream",
                "size": len(raw),
                "offset": offset,
                "dataBase64": base64.b64encode(chunk).decode("ascii"),
            }
        })

    def handle_artifact_create(self) -> None:
        if not self.require_permission("file_write"):
            return
        payload = self.read_json()
        if payload is None:
            return
        source = payload.get("source")
        if not isinstance(source, dict):
            self.send_error_json(HTTPStatus.BAD_REQUEST, ErrorCode.BAD_REQUEST, "source is required")
            return
        source_type = int(source.get("type", 0))
        artifact_id = "artifact-" + uuid.uuid4().hex
        name = str(payload.get("name") or f"{artifact_id}.bin")
        mime_type = str(payload.get("mimeType") or "application/octet-stream")
        self.state.config.artifact_root.mkdir(parents=True, exist_ok=True)
        out_path = (self.state.config.artifact_root / artifact_id / name).resolve()
        out_path.parent.mkdir(parents=True, exist_ok=True)
        try:
            if source_type == int(SourceType.WORKSPACE_FILE):
                self.copy_workspace_artifact(source, out_path)
            elif source_type == int(SourceType.REMOTE_URL):
                self.copy_remote_artifact(source, out_path)
            elif source_type == int(SourceType.INLINE_PAYLOAD):
                self.copy_inline_artifact(source, out_path)
            else:
                self.send_error_json(HTTPStatus.BAD_REQUEST, ErrorCode.BAD_REQUEST, "unsupported source.type")
                return
        except ValueError as err:
            self.send_error_json(HTTPStatus.BAD_REQUEST, ErrorCode.BAD_REQUEST, str(err))
            return
        except OSError as err:
            self.send_error_json(HTTPStatus.BAD_REQUEST, ErrorCode.BAD_REQUEST, str(err))
            return
        size = out_path.stat().st_size
        if size > self.state.config.max_artifact_bytes:
            shutil.rmtree(out_path.parent, ignore_errors=True)
            self.send_error_json(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, ErrorCode.PAYLOAD_TOO_LARGE, "artifact exceeds maxArtifactBytes")
            return
        artifact = {
            "id": artifact_id,
            "name": name,
            "mimeType": mime_type,
            "size": size,
            "url": f"/api/generated-artifacts/download/{artifact_id}",
            "createdAt": now_ms(),
        }
        self.state.artifacts[artifact_id] = {"artifact": artifact, "path": str(out_path)}
        self.send_json(HTTPStatus.OK, {"artifact": artifact})

    def copy_workspace_artifact(self, source: dict[str, Any], out_path: Path) -> None:
        if self.state.config.workspace_root is None:
            raise ValueError("fixtures.workspaceRoot is required for source.type=1")
        raw_path = source.get("path")
        if not isinstance(raw_path, str) or not raw_path.strip():
            raise ValueError("source.path is required for source.type=1")
        src = Path(raw_path).expanduser()
        if not src.is_absolute():
            src = self.state.config.workspace_root / src
        src = src.resolve()
        if not is_relative_to(src, self.state.config.workspace_root):
            raise ValueError("source.path must stay inside fixtures.workspaceRoot")
        if not src.is_file():
            raise ValueError("source.path file not found")
        shutil.copyfile(src, out_path)

    def copy_remote_artifact(self, source: dict[str, Any], out_path: Path) -> None:
        url = source.get("url")
        if not isinstance(url, str) or not url.startswith(("http://", "https://")):
            raise ValueError("source.url must be http or https for source.type=2")
        request = Request(url, headers={"user-agent": "nexusgen-local-broker/1"})
        try:
            with urlopen(request, timeout=30) as resp, out_path.open("wb") as f:
                shutil.copyfileobj(resp, f, length=1024 * 256)
        except (HTTPError, URLError) as err:
            raise ValueError(f"remote artifact fetch failed: {err}") from err

    def copy_inline_artifact(self, source: dict[str, Any], out_path: Path) -> None:
        if isinstance(source.get("dataBase64"), str):
            raw = base64.b64decode(source["dataBase64"], validate=True)
        elif isinstance(source.get("data"), str):
            raw = source["data"].encode("utf-8")
        else:
            raise ValueError("source.dataBase64 or source.data is required for source.type=3")
        out_path.write_bytes(raw)

    def handle_download_artifact(self, artifact_id: str) -> None:
        entry = self.state.artifacts.get(artifact_id)
        if not isinstance(entry, dict):
            self.send_error_json(HTTPStatus.NOT_FOUND, ErrorCode.NOT_FOUND, "artifact not found")
            return
        path = Path(str(entry["path"]))
        if not path.is_file():
            self.send_error_json(HTTPStatus.NOT_FOUND, ErrorCode.NOT_FOUND, "artifact file not found")
            return
        raw = path.read_bytes()
        self.send_response(int(HTTPStatus.OK))
        self.send_header("content-type", entry["artifact"].get("mimeType") or "application/octet-stream")
        self.send_header("content-length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def handle_capability_invoke(self) -> None:
        payload = self.read_json()
        if payload is None:
            return
        capability_id = payload.get("capabilityId")
        if not isinstance(capability_id, str) or not capability_id:
            self.send_error_json(HTTPStatus.BAD_REQUEST, ErrorCode.BAD_REQUEST, "capabilityId is required")
            return
        mode = int(payload.get("mode", int(InvocationMode.SYNC)))
        arguments = payload.get("arguments") if isinstance(payload.get("arguments"), dict) else {}
        self.invoke_capability(capability_id, mode, arguments)

    def handle_runtime_access(self, runtime_install_id: str) -> None:
        if runtime_install_id != self.state.config.runtime_install_id:
            self.send_error_json(HTTPStatus.NOT_FOUND, ErrorCode.NOT_FOUND, "runtimeInstallId not found")
            return
        items = []
        for capability_id, capability in self.state.config.capabilities.items():
            if not self.capability_allowed_for_runtime(capability):
                continue
            items.append(self.capability_view(capability_id, capability))
        self.send_json(HTTPStatus.OK, {"runtimeInstallId": runtime_install_id, "capabilities": items})

    def capability_allowed_for_runtime(self, capability: dict[str, Any]) -> bool:
        allowed_domains = set()
        access = self.state.manifest.get("runtimeToolAccess")
        if isinstance(access, dict):
            for value in access.get("allowedDomains", []):
                if isinstance(value, str):
                    allowed_domains.add(value)
        domain = str(capability.get("domain", "unknown"))
        if allowed_domains and domain not in allowed_domains:
            return False
        return int(capability.get("availability", int(Availability.AVAILABLE))) == int(Availability.AVAILABLE)

    def capability_view(self, capability_id: str, capability: dict[str, Any]) -> dict[str, Any]:
        schema = capability.get("inputSchema")
        if not isinstance(schema, dict):
            schema = {"type": "object", "additionalProperties": True}
        return {
            "id": capability_id,
            "name": capability.get("name") or capability_id,
            "domain": capability.get("domain") or "unknown",
            "description": capability.get("description") or "",
            "executionMode": int(capability.get("executionMode", int(InvocationMode.SYNC))),
            "riskLevel": int(capability.get("riskLevel", 1)),
            "inputSchema": schema,
        }

    def handle_runtime_invoke(self, runtime_install_id: str, capability_id: str) -> None:
        if runtime_install_id != self.state.config.runtime_install_id:
            self.send_error_json(HTTPStatus.NOT_FOUND, ErrorCode.NOT_FOUND, "runtimeInstallId not found")
            return
        payload = self.read_json()
        if payload is None:
            return
        arguments = payload.get("arguments") if isinstance(payload.get("arguments"), dict) else payload
        capability = self.state.config.capabilities.get(capability_id)
        if not isinstance(capability, dict) or not self.capability_allowed_for_runtime(capability):
            self.send_error_json(HTTPStatus.NOT_FOUND, ErrorCode.NOT_FOUND, "capability not available for runtime")
            return
        mode = int(capability.get("executionMode", int(InvocationMode.SYNC))) if isinstance(capability, dict) else int(InvocationMode.SYNC)
        self.invoke_capability(capability_id, mode, arguments)

    def invoke_capability(self, capability_id: str, mode: int, arguments: dict[str, Any]) -> None:
        if not self.require_permission("app_tool_call"):
            return
        capability = self.state.config.capabilities.get(capability_id)
        if not isinstance(capability, dict):
            self.send_error_json(HTTPStatus.NOT_FOUND, ErrorCode.NOT_FOUND, "capability not registered")
            return
        if int(capability.get("availability", int(Availability.AVAILABLE))) != int(Availability.AVAILABLE):
            self.send_error_json(HTTPStatus.SERVICE_UNAVAILABLE, ErrorCode.PROVIDER_UNAVAILABLE, "capability unavailable")
            return
        if mode == int(InvocationMode.ASYNC):
            job_id = "job-" + uuid.uuid4().hex
            result = self.execute_provider(capability, arguments)
            status = int(JobStatus.SUCCEEDED) if "error" not in result else int(JobStatus.FAILED)
            self.state.jobs[job_id] = {
                "id": job_id,
                "status": status,
                "capabilityId": capability_id,
                "result": result,
                "createdAt": now_ms(),
                "updatedAt": now_ms(),
            }
            self.send_json(HTTPStatus.ACCEPTED, {"job": self.state.jobs[job_id]})
            return
        result = self.execute_provider(capability, arguments)
        if "error" in result:
            self.send_json(HTTPStatus.BAD_GATEWAY, result)
            return
        self.send_json(HTTPStatus.OK, {"result": result})

    def execute_provider(self, capability: dict[str, Any], arguments: dict[str, Any]) -> dict[str, Any]:
        provider_kind = int(capability.get("providerKind", int(ProviderKind.FIXTURE)))
        if provider_kind == int(ProviderKind.UNAVAILABLE):
            return {"error": {"code": int(ErrorCode.PROVIDER_UNAVAILABLE), "message": "provider unavailable"}}
        if provider_kind == int(ProviderKind.LOCAL_HTTP):
            return self.execute_local_http(capability, arguments)
        fixture = capability.get("fixtureResult")
        if isinstance(fixture, dict):
            return fixture
        return {"echo": arguments}

    def execute_local_http(self, capability: dict[str, Any], arguments: dict[str, Any]) -> dict[str, Any]:
        endpoint = capability.get("endpoint")
        if not isinstance(endpoint, str) or not endpoint.startswith(("http://", "https://")):
            return {"error": {"code": int(ErrorCode.BAD_REQUEST), "message": "local http endpoint is required"}}
        body = json_bytes({"arguments": arguments})
        request = Request(endpoint, data=body, headers={"content-type": "application/json"}, method="POST")
        try:
            with urlopen(request, timeout=int(capability.get("timeoutSeconds", 30))) as resp:
                raw = resp.read()
        except (HTTPError, URLError) as err:
            return {"error": {"code": int(ErrorCode.UPSTREAM_ERROR), "message": str(err)}}
        try:
            decoded = json.loads(raw.decode("utf-8"))
        except json.JSONDecodeError:
            return {"content": raw.decode("utf-8", errors="replace")}
        return decoded if isinstance(decoded, dict) else {"value": decoded}

    def handle_get_job(self, job_id: str) -> None:
        job = self.state.jobs.get(job_id)
        if not isinstance(job, dict):
            self.send_error_json(HTTPStatus.NOT_FOUND, ErrorCode.NOT_FOUND, "job not found")
            return
        self.send_json(HTTPStatus.OK, {"job": job})

    def handle_mcp(self, runtime_install_id: str) -> None:
        payload = self.read_json()
        if payload is None:
            return
        request_id = payload.get("id")
        method = payload.get("method")
        if runtime_install_id != self.state.config.runtime_install_id:
            self.send_json(HTTPStatus.OK, self.mcp_error(request_id, ErrorCode.NOT_FOUND, "runtimeInstallId not found"))
            return
        if method == "initialize":
            self.send_json(HTTPStatus.OK, {
                "jsonrpc": "2.0",
                "id": request_id,
                "result": {
                    "protocolVersion": "2025-03-26",
                    "serverInfo": {"name": "nexusgen-local-broker", "version": "1"},
                    "capabilities": {"tools": {}},
                },
            })
            return
        if method == "ping":
            self.send_json(HTTPStatus.OK, {"jsonrpc": "2.0", "id": request_id, "result": {}})
            return
        if method == "tools/list":
            tools = []
            for capability_id, capability in self.state.config.capabilities.items():
                if not self.capability_allowed_for_runtime(capability):
                    continue
                view = self.capability_view(capability_id, capability)
                tools.append({
                    "name": capability_id,
                    "description": view["description"],
                    "inputSchema": view["inputSchema"],
                })
            self.send_json(HTTPStatus.OK, {"jsonrpc": "2.0", "id": request_id, "result": {"tools": tools}})
            return
        if method == "tools/call":
            params = payload.get("params") if isinstance(payload.get("params"), dict) else {}
            name = params.get("name")
            if not isinstance(name, str):
                self.send_json(HTTPStatus.OK, self.mcp_error(request_id, ErrorCode.BAD_REQUEST, "params.name is required"))
                return
            arguments = params.get("arguments") if isinstance(params.get("arguments"), dict) else {}
            capability = self.state.config.capabilities.get(name)
            if not isinstance(capability, dict) or not self.capability_allowed_for_runtime(capability):
                self.send_json(HTTPStatus.OK, self.mcp_tool_result(request_id, True, {"error": {"code": int(ErrorCode.NOT_FOUND)}}))
                return
            if "app_tool_call" not in self.state.config.permissions:
                self.send_json(HTTPStatus.OK, self.mcp_tool_result(request_id, True, {"error": {"code": int(ErrorCode.FORBIDDEN)}}))
                return
            result = self.execute_provider(capability, arguments)
            self.send_json(HTTPStatus.OK, self.mcp_tool_result(request_id, "error" in result, result))
            return
        self.send_json(HTTPStatus.OK, self.mcp_error(request_id, ErrorCode.BAD_REQUEST, "unsupported method"))

    def mcp_error(self, request_id: Any, code: ErrorCode, message: str) -> dict[str, Any]:
        return {"jsonrpc": "2.0", "id": request_id, "error": {"code": -int(code), "message": message}}

    def mcp_tool_result(self, request_id: Any, is_error: bool, structured: dict[str, Any]) -> dict[str, Any]:
        text = structured.get("summary") if isinstance(structured.get("summary"), str) else json.dumps(structured, ensure_ascii=False)
        return {
            "jsonrpc": "2.0",
            "id": request_id,
            "result": {
                "isError": is_error,
                "content": [{"type": "text", "text": text}],
                "structuredContent": structured,
            },
        }


class LocalBrokerServer(ThreadingHTTPServer):
    def __init__(self, address: tuple[str, int], state: LocalBrokerState) -> None:
        super().__init__(address, LocalBrokerHandler)
        self.state = state


def main() -> int:
    parser = argparse.ArgumentParser(description="Run the marketplace local App Broker simulator.")
    parser.add_argument("--config", required=True, help="Path to an explicit local-app-broker JSON config.")
    args = parser.parse_args()

    config = load_config(Path(args.config).expanduser().resolve())
    config.file_root.mkdir(parents=True, exist_ok=True)
    config.artifact_root.mkdir(parents=True, exist_ok=True)
    state = LocalBrokerState(config)
    server = LocalBrokerServer((config.host, config.port), state)
    print(f"[local-broker] listening on http://{config.host}:{config.port}", flush=True)
    print(f"[local-broker] appId={config.app_id} runtimeInstallId={config.runtime_install_id}", flush=True)
    server.serve_forever()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
