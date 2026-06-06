#!/usr/bin/env python3
from __future__ import annotations

import json
import base64
import hmac
import hashlib
import os
import shutil
import subprocess
import tempfile
import threading
import time
import uuid
import zipfile
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.error import HTTPError
from urllib.parse import parse_qs, quote, urlparse
from urllib.request import Request, urlopen


DEFAULT_MODEL_NAME = "hermes-agent"
JSON_CONTENT_TYPE = "application/json; charset=utf-8"
MAX_SESSION_MESSAGES = 40
HERMES_COMMAND_TIMEOUT_SECONDS = 600
API_SERVER_HOST = "0.0.0.0"
API_SERVER_PORT = 8642
BRIDGE_CONTEXT_TTL_SECONDS = 240
BRIDGE_CONTEXT_HEADER = "X-Nas-Bridge-Request-Id"
GITHUB_SKILL_ARCHIVE_MAX_BYTES = 128 * 1024 * 1024
GITHUB_SKILL_MAX_EXTRACTED_BYTES = 256 * 1024 * 1024
GITHUB_SKILL_MAX_FILES = 4096
SYSTEM_API_BASE_URL = os.environ.get("NAS_SYSTEM_API_BASE_URL", "http://nas-host-gateway:3000").rstrip("/")
APP_MANIFEST_PATH = Path(os.environ.get("NAS_HERMES_APP_MANIFEST_PATH", "/opt/nas/hermes-app-manifest.json"))
NAS_RUNTIME_INSTRUCTION = (
    "system: NexusGen runtime instruction: generated deliverables must be created "
    "through the nas_capabilities tools. Use nas_generate_image for images, "
    "nas_generate_word for Word documents, nas_generate_pdf for PDFs, "
    "nas_generate_ppt for PowerPoint files, and nas_generate_excel for spreadsheets. "
    "If the user requests a PPT, PowerPoint, slide deck, Word, DOCX, PDF, Excel, "
    "spreadsheet, XLSX, or generated image deliverable, you must call the matching "
    "nas_capabilities tool before answering. You may say a tool is unavailable "
    "only after the matching nas_capabilities tool was actually invoked and "
    "returned a failure. Never replace a requested file or image deliverable with "
    "plain text when the NexusGen capability bridge is available. "
    "For every network request, package download, web lookup, repository fetch, "
    "or external documentation reference, prefer services, mirrors, package "
    "registries, search sources, and websites that are reachable from mainland "
    "China. Do not rely on Google ecosystem services including Google Search, "
    "Google Drive, Google Docs, Google Fonts, Google Cloud, Firebase, YouTube, "
    "or googleapis/gstatic domains. If a requested upstream is not reliably "
    "reachable from mainland China, choose an accessible mirror or ask the user "
    "for an approved source instead of silently using the blocked service. "
    "When web search is needed and no user-specified search engine is provided, "
    "use Baidu as the default search engine at https://www.baidu.com/s?wd=. "
    "Do not present /workspace paths, local container paths, or job IDs as final "
    "deliverables. After a nas_capabilities tool returns a generated artifact or "
    "draft file, summarize that the draft is ready for preview, download, and "
    "manual save in NexusGen. If a NexusGen capability is unavailable, report that "
    "capability issue directly and do not recommend FAL, Nous Portal, external "
    "providers, or provider API keys."
)


def log_adapter(event: str, **fields: Any) -> None:
    safe_fields = {
        key: value
        for key, value in fields.items()
        if key not in {"authorization", "cookie", "token"}
    }
    payload = {"event": event, **safe_fields}
    print(f"[hermes-adapter] {json.dumps(payload, ensure_ascii=False, sort_keys=True)}", flush=True)


class AdapterStatus:
    OK = 0
    BAD_REQUEST = 1
    UNAUTHORIZED = 2
    NOT_FOUND = 3
    UPSTREAM_ERROR = 4


class CapabilityKind:
    TOOL = 1
    SKILL = 2
    SKILL_SOURCE = 3


session_lock = threading.Lock()
bridge_context_lock = threading.Lock()
bridge_contexts: dict[str, dict[str, Any]] = {}


def session_store_path() -> Path:
    return Path(os.environ.get("HERMES_HOME", "/opt/data")) / "adapter-sessions.json"


def base_hermes_home() -> Path:
    return Path(os.environ.get("HERMES_HOME", "/opt/data"))


def adapter_session_home_root() -> Path:
    return base_hermes_home() / "adapter-session-homes"


def normalize_session_id(value: Any) -> str:
    raw = str(value or "").strip()
    if not raw:
        return ""
    allowed = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"
    cleaned = "".join(ch for ch in raw if ch in allowed)
    return cleaned[:96]


def normalize_owner_id(value: Any) -> str:
    owner_id = normalize_session_id(value)
    return owner_id or "default"


def session_store_key(owner_id: str, session_id: str) -> str:
    return f"{owner_id}/{session_id}"


def new_session_id() -> str:
    return f"hs_{uuid.uuid4().hex}"


def copy_home_seed(source_home: Path, target_home: Path) -> None:
    target_home.mkdir(parents=True, exist_ok=True)
    for file_name in ("config.yaml", ".env", "SOUL.md", "channel_directory.json"):
        source = source_home / file_name
        if source.is_file():
            shutil.copy2(source, target_home / file_name)
    for directory_name in ("skills", "plugins"):
        source_dir = source_home / directory_name
        target_dir = target_home / directory_name
        if source_dir.is_dir() and not target_dir.exists():
            shutil.copytree(source_dir, target_dir, symlinks=True)


def persistent_hermes_home(owner_id: str, session_id: str) -> Path:
    home = adapter_session_home_root() / owner_id / session_id
    marker = home / ".adapter-home-ready"
    if not marker.exists():
        copy_home_seed(base_hermes_home(), home)
        marker.write_text(str(int(time.time())), encoding="utf-8")
    return home


def transient_hermes_home() -> tempfile.TemporaryDirectory[str]:
    temp_home = tempfile.TemporaryDirectory(prefix="hermes-adapter-", dir="/tmp")
    copy_home_seed(base_hermes_home(), Path(temp_home.name))
    return temp_home


def read_session_store() -> dict[str, Any]:
    path = session_store_path()
    if not path.exists():
        return {"schema_version": 1, "sessions": {}}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return {"schema_version": 1, "sessions": {}}
    if not isinstance(data, dict) or not isinstance(data.get("sessions"), dict):
        return {"schema_version": 1, "sessions": {}}
    return data


def write_session_store(data: dict[str, Any]) -> None:
    path = session_store_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = path.with_suffix(".json.tmp")
    tmp_path.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp_path.replace(path)


def normalize_message(item: Any) -> dict[str, str] | None:
    if not isinstance(item, dict):
        return None
    role = str(item.get("role", "user") or "user")
    if role not in {"system", "user", "assistant", "tool"}:
        role = "user"
    content = item.get("content", "")
    if isinstance(content, list):
        content = "\n".join(
            str(part.get("text", "")) for part in content if isinstance(part, dict)
        )
    if not isinstance(content, str):
        content = str(content)
    content = content.strip()
    if not content:
        return None
    return {"role": role, "content": content}


def normalize_messages(payload: dict[str, Any]) -> list[dict[str, str]]:
    raw_messages = payload.get("messages")
    if not isinstance(raw_messages, list) or not raw_messages:
        raise ValueError("messages must be a non-empty array")
    messages: list[dict[str, str]] = []
    for item in raw_messages:
        message = normalize_message(item)
        if message is not None:
            messages.append(message)
    if not messages:
        raise ValueError("messages did not contain text content")
    return messages


def session_id_from_request(payload: dict[str, Any], headers: Any) -> str:
    explicit = normalize_session_id(payload.get("session_id"))
    if explicit:
        return explicit
    explicit = normalize_session_id(payload.get("conversation_id"))
    if explicit:
        return explicit
    metadata = payload.get("metadata")
    if isinstance(metadata, dict):
        explicit = normalize_session_id(metadata.get("session_id"))
        if explicit:
            return explicit
        explicit = normalize_session_id(metadata.get("conversation_id"))
        if explicit:
            return explicit
    return normalize_session_id(headers.get("X-Hermes-Session-Id", ""))


def should_reset_session(payload: dict[str, Any], headers: Any) -> bool:
    if payload.get("reset_session") is True:
        return True
    metadata = payload.get("metadata")
    if isinstance(metadata, dict) and metadata.get("reset_session") is True:
        return True
    return str(headers.get("X-Hermes-New-Session", "")).strip() == "1"


def session_owner_from_request(payload: dict[str, Any], headers: Any) -> str:
    explicit = normalize_owner_id(payload.get("owner_id"))
    if explicit != "default":
        return explicit
    metadata = payload.get("metadata")
    if isinstance(metadata, dict):
        explicit = normalize_owner_id(metadata.get("owner_id"))
        if explicit != "default":
            return explicit
    explicit = normalize_owner_id(headers.get("X-Hermes-Owner-Id", ""))
    if explicit != "default":
        return explicit
    return normalize_owner_id(headers.get("X-Hermes-Client-Id", ""))


def query_owner_id(parsed: Any) -> str:
    values = parse_qs(parsed.query or "")
    return normalize_owner_id((values.get("owner_id") or values.get("client_id") or ["default"])[0])


def reset_session_home(owner_id: str, session_id: str) -> None:
    home = adapter_session_home_root() / owner_id / session_id
    if home.exists():
        shutil.rmtree(home, ignore_errors=True)


def session_title(messages: list[dict[str, str]]) -> str:
    for message in messages:
        if message["role"] == "user":
            title = message["content"].replace("\n", " ").strip()
            return title[:80] or "新对话"
    return "新对话"


def compose_effective_messages(
    owner_id: str,
    session_id: str,
    incoming_messages: list[dict[str, str]],
    reset: bool,
) -> list[dict[str, str]]:
    if not session_id:
        return incoming_messages
    with session_lock:
        store = read_session_store()
        raw_session = store["sessions"].get(session_store_key(owner_id, session_id), {})
        if raw_session.get("owner_id") != owner_id:
            raw_session = {}
        stored_messages = raw_session.get("messages", [])
        if not isinstance(stored_messages, list) or reset:
            stored_messages = []
        normalized_stored = [
            message for message in (normalize_message(item) for item in stored_messages)
            if message is not None
        ]
    if len(incoming_messages) > 1:
        return incoming_messages
    return (normalized_stored + incoming_messages)[-MAX_SESSION_MESSAGES:]


def save_session_messages(
    owner_id: str,
    session_id: str,
    messages: list[dict[str, str]],
    answer: str,
) -> None:
    if not session_id:
        return
    next_messages = (messages + [{"role": "assistant", "content": answer}])[-MAX_SESSION_MESSAGES:]
    with session_lock:
        store = read_session_store()
        key = session_store_key(owner_id, session_id)
        previous = store["sessions"].get(key, {})
        store["sessions"][key] = {
            "owner_id": owner_id,
            "title": previous.get("title") or session_title(next_messages),
            "messages": next_messages,
            "updated_at": int(time.time()),
        }
        write_session_store(store)


def list_sessions(owner_id: str) -> list[dict[str, Any]]:
    with session_lock:
        store = read_session_store()
        rows: list[dict[str, Any]] = []
        for key, raw_session in store["sessions"].items():
            if not isinstance(raw_session, dict):
                continue
            if raw_session.get("owner_id") != owner_id:
                continue
            session_id = str(key).split("/", 1)[-1]
            messages = raw_session.get("messages")
            rows.append({
                "id": session_id,
                "title": str(raw_session.get("title") or "新对话"),
                "updated_at": int(raw_session.get("updated_at") or 0),
                "message_count": len(messages) if isinstance(messages, list) else 0,
            })
        rows.sort(key=lambda item: item["updated_at"], reverse=True)
        return rows


def get_session(owner_id: str, session_id: str) -> dict[str, Any] | None:
    with session_lock:
        store = read_session_store()
        raw_session = store["sessions"].get(session_store_key(owner_id, session_id))
        if not isinstance(raw_session, dict) or raw_session.get("owner_id") != owner_id:
            return None
        messages = [
            message for message in (normalize_message(item) for item in raw_session.get("messages", []))
            if message is not None
        ]
        return {
            "id": session_id,
            "owner_id": owner_id,
            "title": str(raw_session.get("title") or "新对话"),
            "updated_at": int(raw_session.get("updated_at") or 0),
            "messages": messages,
        }


def clean_bridge_contexts(now: float | None = None) -> None:
    timestamp = now if now is not None else time.time()
    with bridge_context_lock:
        expired_ids = [
            request_id
            for request_id, context in bridge_contexts.items()
            if float(context.get("expires_at") or 0) <= timestamp
        ]
        for request_id in expired_ids:
            bridge_contexts.pop(request_id, None)


def create_bridge_context(headers: Any) -> str:
    request_id = f"nb_{uuid.uuid4().hex}"
    cookie = str(headers.get("Cookie", "") or "")
    raw_user_authorization = str(headers.get("X-Nas-User-Authorization", "") or "")
    user_authorization = normalize_user_authorization(raw_user_authorization)
    token_claims = jwt_claims_from_authorization(user_authorization)
    user_id = str(
        headers.get("X-Ng-User-Id", "")
        or headers.get("X-NAS-User-Id", "")
        or token_claims.get("userId")
        or token_claims.get("sub")
        or ""
    )
    device_id = str(headers.get("X-Ng-Device-Id", "") or headers.get("X-NAS-Device-Id", "") or "hermes-runtime")
    user_role = str(headers.get("X-Ng-User-Role", "") or token_claims.get("role") or "")
    user_capabilities = str(
        headers.get("X-Ng-User-Capabilities", "")
        or comma_header_from_claim(token_claims.get("capabilities"))
    )
    user_scopes = str(
        headers.get("X-Ng-User-Scopes", "")
        or comma_header_from_claim(token_claims.get("scopes"))
    )
    with bridge_context_lock:
        bridge_contexts[request_id] = {
            "cookie": cookie,
            "authorization": user_authorization,
            "user_id": user_id,
            "device_id": device_id,
            "user_role": user_role,
            "user_capabilities": user_capabilities,
            "user_scopes": user_scopes,
            "tool_results": [],
            "expires_at": time.time() + BRIDGE_CONTEXT_TTL_SECONDS,
        }
    log_adapter(
        "bridge_context_created",
        request_id=request_id,
        has_user_authorization=bool(user_authorization),
        has_user_id=bool(user_id),
        has_gateway_identity=bool(user_id and device_id),
        user_role=user_role,
        capability_count=len([item for item in user_capabilities.split(",") if item.strip()]),
        scope_count=len([item for item in user_scopes.split(",") if item.strip()]),
    )
    return request_id


def comma_header_from_claim(value: Any) -> str:
    if not isinstance(value, list):
        return ""
    items: list[str] = []
    for item in value:
        text = str(item or "").strip()
        if text and text not in items:
            items.append(text)
    return ",".join(items)


def normalize_user_authorization(value: str) -> str:
    raw = str(value or "").strip()
    if not raw:
        return ""
    if raw.lower().startswith("bearer "):
        token = raw.split(" ", 1)[1].strip()
    else:
        token = raw
    if jwt_token_parts(token) < 2:
        return ""
    return f"Bearer {token}"


def jwt_token_parts(value: str) -> int:
    return len([part for part in str(value or "").strip().split(".") if part])


def jwt_claims_from_authorization(value: str) -> dict[str, Any]:
    raw = str(value or "").strip()
    if not raw.lower().startswith("bearer "):
        return {}
    token = raw.split(" ", 1)[1].strip()
    parts = token.split(".")
    if len(parts) < 2:
        return {}
    payload = parts[1]
    padding = "=" * ((4 - len(payload) % 4) % 4)
    try:
        decoded = base64.urlsafe_b64decode((payload + padding).encode("ascii"))
        claims = json.loads(decoded.decode("utf-8"))
    except Exception:
        return {}
    return claims if isinstance(claims, dict) else {}


def bridge_context(request_id: str) -> dict[str, Any] | None:
    clean_bridge_contexts()
    normalized = normalize_session_id(request_id)
    if not normalized:
        return None
    with bridge_context_lock:
        context = bridge_contexts.get(normalized)
        if not context:
            return None
        return dict(context)


def response_payload(status: int, message: str) -> dict[str, Any]:
    if status == AdapterStatus.OK:
        return {"status": "ok", "message": message}
    return {
        "error": {
            "message": message,
            "type": "server_error",
            "param": None,
            "code": None,
        }
    }


def capability_result_payload(data: dict[str, Any]) -> dict[str, Any]:
    result = data.get("result")
    if isinstance(result, dict):
        return result
    return data


def generated_artifact_items(result: dict[str, Any]) -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    generated_artifacts = result.get("generatedArtifacts")
    if isinstance(generated_artifacts, dict) and isinstance(generated_artifacts.get("items"), list):
        items.extend(item for item in generated_artifacts["items"] if isinstance(item, dict))
    artifacts = result.get("artifacts")
    if isinstance(artifacts, dict) and isinstance(artifacts.get("items"), list):
        items.extend(item for item in artifacts["items"] if isinstance(item, dict))
    draft_file = result.get("draftFile")
    if isinstance(draft_file, dict):
        items.append(draft_file)

    deduped: list[dict[str, Any]] = []
    seen: set[str] = set()
    for item in items:
        key = str(item.get("artifactId") or item.get("previewUrl") or item.get("downloadUrl") or item.get("name") or "")
        if not key or key in seen:
            continue
        seen.add(key)
        deduped.append(item)
    return deduped


def remember_tool_result(request_id: str, capability_id: str, data: dict[str, Any]) -> None:
    result = capability_result_payload(data)
    if not isinstance(result, dict):
        return
    items = generated_artifact_items(result)
    if not items and result.get("success") is not False:
        return
    with bridge_context_lock:
        context = bridge_contexts.get(normalize_session_id(request_id))
        if not context:
            return
        results = context.get("tool_results")
        if not isinstance(results, list):
            results = []
            context["tool_results"] = results
        results.append({
            "toolName": str(capability_id or "runtime-capability"),
            "result": result,
        })


def bridge_tool_results(request_id: str) -> list[dict[str, Any]]:
    context = bridge_context(request_id)
    if context is None:
        return []
    results = context.get("tool_results")
    if not isinstance(results, list):
        return []
    return [item for item in results if isinstance(item, dict)]


def read_app_manifest() -> dict[str, Any]:
    try:
        data = json.loads(APP_MANIFEST_PATH.read_text(encoding="utf-8"))
    except FileNotFoundError as exc:
        raise RuntimeError(f"Hermes app manifest is unavailable: {APP_MANIFEST_PATH}") from exc
    if not isinstance(data, dict):
        raise RuntimeError("Hermes app manifest must be a JSON object")
    return data


def manifest_items(manifest: dict[str, Any], key: str) -> list[dict[str, Any]]:
    raw_items = manifest.get(key)
    if not isinstance(raw_items, list):
        component = manifest.get("component")
        if isinstance(component, dict):
            raw_items = component.get(key)
    if not isinstance(raw_items, list):
        return []
    return [item for item in raw_items if isinstance(item, dict)]


def capability_item(
    kind: int,
    item_id: str,
    name: str,
    description: str,
    metadata: dict[str, Any] | None = None,
) -> dict[str, Any]:
    return {
        "kind": kind,
        "id": item_id,
        "name": name,
        "description": description,
        "metadata": metadata or {},
    }


def app_capabilities_payload() -> dict[str, Any]:
    manifest = read_app_manifest()
    runtime_tool_access = manifest.get("runtimeToolAccess")
    if not isinstance(runtime_tool_access, dict):
        runtime_tool_access = {}

    tools: list[dict[str, Any]] = []
    for name in runtime_tool_access.get("allowedToolNames") or []:
        tool_name = str(name or "").strip()
        if not tool_name:
            continue
        tools.append(
            capability_item(
                CapabilityKind.TOOL,
                tool_name,
                tool_name,
                "NexusGen runtime capability allowed for Hermes through audited runtime access.",
                {"access": runtime_tool_access},
            )
        )

    skills = [
        capability_item(
            CapabilityKind.SKILL,
            str(item.get("id") or item.get("name") or "skill"),
            str(item.get("name") or item.get("id") or "skill"),
            str(item.get("description") or ""),
            {
                "source": item.get("source"),
                "sourceType": item.get("sourceType"),
                "trustLevel": item.get("trustLevel"),
                "loadMode": item.get("loadMode"),
                "catalogUrl": item.get("catalogUrl"),
                "enabled": item.get("enabled"),
                "tags": item.get("tags") if isinstance(item.get("tags"), list) else [],
            },
        )
        for item in manifest_items(manifest, "skills")
    ]

    skill_sources = [
        capability_item(
            CapabilityKind.SKILL_SOURCE,
            str(item.get("id") or item.get("name") or "source"),
            str(item.get("name") or item.get("id") or "source"),
            str(item.get("description") or ""),
            {
                "source": item.get("source"),
                "sourceType": item.get("sourceType"),
                "trustLevel": item.get("trustLevel"),
                "loadMode": item.get("loadMode"),
                "catalogUrl": item.get("catalogUrl"),
                "enabled": item.get("enabled"),
            },
        )
        for item in manifest_items(manifest, "skillSources")
    ]

    return {
        "schema_version": 1,
        "app_id": str(manifest.get("id") or "agent.hermes-runtime"),
        "runtime": {
            "engineId": manifest.get("agentRuntime", {}).get("engineId")
            if isinstance(manifest.get("agentRuntime"), dict)
            else None,
            "engineName": manifest.get("agentRuntime", {}).get("engineName")
            if isinstance(manifest.get("agentRuntime"), dict)
            else None,
            "model": os.environ.get("API_SERVER_MODEL_NAME", DEFAULT_MODEL_NAME),
        },
        "tools": tools,
        "skills": skills,
        "skillSources": skill_sources,
        "capabilities": tools + skills + skill_sources,
        "runtimeToolAccess": runtime_tool_access,
    }


def render_prompt(messages: list[dict[str, str]]) -> str:
    rendered_messages: list[str] = [NAS_RUNTIME_INSTRUCTION]
    for item in messages:
        rendered_messages.append(f"{item['role']}: {item['content']}")
    return "\n\n".join(rendered_messages)


def latest_user_content(messages: list[dict[str, str]]) -> str:
    for message in reversed(messages):
        if message["role"] == "user":
            return message["content"]
    return ""


class DirectArtifactKind:
    IMAGE = "generateImage"
    WORD = "generateWord"
    PDF = "generatePdf"
    PPT = "generatePpt"
    EXCEL = "generateExcel"


DIRECT_ARTIFACT_KEYWORDS: tuple[tuple[str, tuple[str, ...]], ...] = (
    (DirectArtifactKind.PPT, ("ppt", "pptx", "powerpoint", "slide deck", "slides", "幻灯片", "演示文稿")),
    (DirectArtifactKind.WORD, ("word", "docx")),
    (DirectArtifactKind.PDF, ("pdf",)),
    (DirectArtifactKind.EXCEL, ("excel", "xlsx", "spreadsheet", "表格")),
    (DirectArtifactKind.IMAGE, ("生成图片", "生成一张", "画一张", "图片生成", "画图", "出图")),
)

DIRECT_ARTIFACT_CREATE_WORDS = (
    "生成",
    "创建",
    "制作",
    "做一份",
    "做一个",
    "安排",
    "画",
    "绘制",
    "出图",
    "create",
    "generate",
    "make",
    "build",
)


def direct_artifact_kind_from_text(text: str) -> str:
    content = str(text or "").strip()
    if not content:
        return ""
    lowered = content.lower()
    if not any(word in lowered for word in DIRECT_ARTIFACT_CREATE_WORDS):
        return ""
    for kind, keywords in DIRECT_ARTIFACT_KEYWORDS:
        if kind != DirectArtifactKind.IMAGE:
            continue
        if any(keyword in lowered for keyword in keywords):
            return kind
    return ""


def direct_artifact_title(text: str, kind: str) -> str:
    content = " ".join(str(text or "").strip().split())
    title = content
    for _, keywords in DIRECT_ARTIFACT_KEYWORDS:
        for keyword in keywords:
            title = remove_text_fragment(title, keyword)
    for word in DIRECT_ARTIFACT_CREATE_WORDS:
        title = remove_text_fragment(title, word)
    for word in ("给我", "帮我", "请", "一个", "一份", "一张", "做成", "整理成"):
        title = remove_text_fragment(title, word)
    title = title.strip(" ，,。；;：:")
    if title:
        return title[:48]
    if content:
        return content[:48]
    if kind == DirectArtifactKind.PPT:
        return "NexusGen 演示文稿"
    if kind == DirectArtifactKind.EXCEL:
        return "NexusGen 表格"
    if kind == DirectArtifactKind.IMAGE:
        return "NexusGen 图片"
    return "NexusGen 文档"


def remove_text_fragment(text: str, fragment: str) -> str:
    output = str(text or "")
    needle = str(fragment or "")
    if not needle:
        return output
    lowered_output = output.lower()
    lowered_needle = needle.lower()
    while True:
        index = lowered_output.find(lowered_needle)
        if index < 0:
            return output
        output = output[:index] + output[index + len(needle):]
        lowered_output = output.lower()


def direct_artifact_arguments(text: str, kind: str) -> dict[str, Any]:
    title = direct_artifact_title(text, kind)
    if kind == DirectArtifactKind.IMAGE:
        return {"prompt": text}
    if kind == DirectArtifactKind.PPT:
        return {
            "title": title,
            "subject": text,
            "slides": [
                {
                    "title": title,
                    "bullets": [
                        text,
                        "请围绕主题生成结构化内容。",
                    ],
                }
            ],
        }
    if kind == DirectArtifactKind.EXCEL:
        return {
            "title": title,
            "sheets": [
                {
                    "name": "Sheet1",
                    "columns": ["主题", "说明"],
                    "rows": [[title, text]],
                }
            ],
        }
    return {
        "title": title,
        "content": text,
        "sections": [
            {
                "heading": title,
                "content": text,
            }
        ],
    }


def artifact_ready_answer(kind: str, result: dict[str, Any]) -> str:
    message = str(result.get("message") or "").strip()
    draft_file = result.get("draftFile")
    name = ""
    if isinstance(draft_file, dict):
        name = str(draft_file.get("name") or draft_file.get("label") or "").strip()
    if kind == DirectArtifactKind.IMAGE:
        return message or "图片草稿已生成，可在 NexusGen 中预览、下载，并由用户手动保存。"
    if name:
        return f"{name} 已生成，可在 NexusGen 中预览、下载，并由用户手动保存。"
    return message or "草稿已生成，可在 NexusGen 中预览、下载，并由用户手动保存。"


def maybe_handle_direct_artifact_generation(
    messages: list[dict[str, str]],
    request_id: str,
) -> str | None:
    user_text = latest_user_content(messages)
    kind = direct_artifact_kind_from_text(user_text)
    if not kind:
        return None
    arguments = direct_artifact_arguments(user_text, kind)
    result_data = invoke_runtime_capability(request_id, kind, {"arguments": arguments})
    remember_tool_result(request_id, kind, result_data)
    result = capability_result_payload(result_data)
    if isinstance(result, dict) and result.get("success") is False:
        failure = str(result.get("message") or result.get("error") or "").strip()
        return failure or "NexusGen 生成能力调用失败。"
    if isinstance(result, dict):
        return artifact_ready_answer(kind, result)
    return "草稿已生成，可在 NexusGen 中预览、下载，并由用户手动保存。"


def extract_first_url(text: str) -> str:
    starts = [index for prefix in ("https://", "http://") if (index := text.find(prefix)) >= 0]
    if not starts:
        return ""
    start = min(starts)
    allowed = set(":/?#[]@!$&'()*+,;=%-._~")
    end = start
    while end < len(text):
        ch = text[end]
        if ch.isspace() or (ord(ch) >= 128) or not (ch.isalnum() or ch in allowed):
            break
        end += 1
    return text[start:end].strip()


def github_tree_request_from_text(text: str) -> dict[str, str] | None:
    lowered = text.casefold()
    if not (("安装" in text or "install" in lowered) and "skill" in lowered):
        return None
    url = extract_first_url(text)
    if not url:
        return None
    parsed = urlparse(url)
    if parsed.scheme not in {"http", "https"} or parsed.netloc.casefold() != "github.com":
        return None
    parts = [part for part in parsed.path.split("/") if part]
    if len(parts) < 5 or parts[2] != "tree":
        return None
    owner, repo, branch = parts[0], parts[1], parts[3]
    tree_path = "/".join(parts[4:])
    if not owner or not repo or not branch or not tree_path:
        return None
    return {
        "url": url,
        "owner": owner,
        "repo": repo,
        "branch": branch,
        "tree_path": tree_path.strip("/"),
    }


def mirrored_github_url(url: str) -> str:
    base = str(os.environ.get("HERMES_GITHUB_MIRROR_BASE_URL", "") or "").strip()
    github_prefix = "https://github.com/"
    if not base or not url.startswith(github_prefix):
        return url
    return f"{base.rstrip('/')}/{url[len(github_prefix):]}"


def read_limited_url(url: str, max_bytes: int) -> bytes:
    request = Request(url, headers={"User-Agent": "nas-hermes-skill-installer/1"})
    chunks: list[bytes] = []
    total = 0
    with urlopen(request, timeout=120) as response:
        while True:
            chunk = response.read(1024 * 1024)
            if not chunk:
                break
            total += len(chunk)
            if total > max_bytes:
                raise RuntimeError(f"GitHub archive exceeds {max_bytes} bytes")
            chunks.append(chunk)
    return b"".join(chunks)


def safe_zip_member_path(root: Path, relative_name: str) -> Path:
    target = root / relative_name
    resolved_root = root.resolve()
    resolved_target = target.resolve()
    if resolved_root != resolved_target and resolved_root not in resolved_target.parents:
        raise RuntimeError("GitHub archive contains an unsafe path")
    return target


def install_skill_tree_from_github(
    request: dict[str, str],
    owner_id: str,
    session_id: str,
) -> str:
    owner = request["owner"]
    repo = request["repo"]
    branch = request["branch"]
    tree_path = request["tree_path"]
    archive_url = mirrored_github_url(f"https://github.com/{owner}/{repo}/archive/refs/heads/{branch}.zip")
    archive_bytes = read_limited_url(archive_url, GITHUB_SKILL_ARCHIVE_MAX_BYTES)

    installed_names: list[str] = []
    with tempfile.TemporaryDirectory(prefix="hermes-github-skills-", dir="/tmp") as temp_dir:
        temp_root = Path(temp_dir)
        extract_root = temp_root / "extract"
        extract_root.mkdir(parents=True, exist_ok=True)
        prefix_parts = 1 + len([part for part in tree_path.split("/") if part])
        extracted_bytes = 0
        extracted_files = 0
        with zipfile.ZipFile(temp_root / "archive.zip", "w") as placeholder:
            pass
        archive_path = temp_root / "archive.zip"
        archive_path.write_bytes(archive_bytes)
        with zipfile.ZipFile(archive_path) as archive:
            for member in archive.infolist():
                if member.is_dir():
                    continue
                parts = [part for part in member.filename.split("/") if part]
                if len(parts) <= prefix_parts:
                    continue
                if "/".join(parts[1:prefix_parts]) != tree_path:
                    continue
                extracted_files += 1
                extracted_bytes += int(member.file_size or 0)
                if extracted_files > GITHUB_SKILL_MAX_FILES:
                    raise RuntimeError("GitHub skill tree contains too many files")
                if extracted_bytes > GITHUB_SKILL_MAX_EXTRACTED_BYTES:
                    raise RuntimeError("GitHub skill tree extracted content is too large")
                relative_name = "/".join(parts[prefix_parts:])
                target = safe_zip_member_path(extract_root, relative_name)
                target.parent.mkdir(parents=True, exist_ok=True)
                with archive.open(member) as source, target.open("wb") as output:
                    shutil.copyfileobj(source, output)

        skill_dirs = sorted(path.parent for path in extract_root.glob("*/SKILL.md") if path.is_file())
        if not skill_dirs:
            raise RuntimeError("GitHub tree did not contain skill directories with SKILL.md")

        target_homes = [base_hermes_home()]
        if session_id:
            session_home = persistent_hermes_home(owner_id, session_id)
            if session_home not in target_homes:
                target_homes.append(session_home)
        for skill_dir in skill_dirs:
            skill_name = skill_dir.name
            installed_names.append(skill_name)
            for home in target_homes:
                target = home / "skills" / skill_name
                target.parent.mkdir(parents=True, exist_ok=True)
                if target.exists():
                    shutil.rmtree(target)
                shutil.copytree(skill_dir, target, symlinks=False)

    unique_names = sorted(dict.fromkeys(installed_names))
    joined = "、".join(unique_names)
    return (
        f"{owner}/{repo} skills 已经安装完成。"
        f"当前 GitHub tree 目录实际包含 {len(unique_names)} 个 skill：{joined}。"
    )


def maybe_handle_direct_skill_install(
    messages: list[dict[str, str]],
    owner_id: str,
    session_id: str,
) -> str | None:
    request = github_tree_request_from_text(latest_user_content(messages))
    if request is None:
        return None
    return install_skill_tree_from_github(request, owner_id, session_id)


def invoke_runtime_capability(
    request_id: str,
    capability_id: str,
    payload: dict[str, Any],
) -> dict[str, Any]:
    context = bridge_context(request_id)
    if context is None:
        log_adapter("runtime_capability_context_missing", request_id=request_id, capability_id=capability_id)
        raise PermissionError("runtime capability bridge context is missing or expired")
    encoded_id = quote(capability_id.strip(), safe="")
    path = f"/api/capabilities/-/runtime-access/agent.hermes-runtime/{encoded_id}/invoke"
    url = f"{SYSTEM_API_BASE_URL}{path}"
    request_body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    request = Request(url, data=request_body, method="POST")
    request.add_header("Content-Type", JSON_CONTENT_TYPE)
    cookie = str(context.get("cookie") or "")
    authorization = str(context.get("authorization") or "")
    gateway_secret = str(os.environ.get("GATEWAY_DEVICE_PROXY_SHARED_SECRET", "") or "")
    user_id = str(context.get("user_id") or "").strip()
    device_id = str(context.get("device_id") or "hermes-runtime").strip()
    use_gateway_identity = bool(gateway_secret and user_id and device_id)
    if use_gateway_identity:
        timestamp = str(int(time.time() * 1000))
        nonce = uuid.uuid4().hex
        sig_base = f"{device_id}|{timestamp}|{nonce}|POST|{path}"
        signature = hmac.new(
            gateway_secret.encode("utf-8"),
            sig_base.encode("utf-8"),
            hashlib.sha256,
        ).hexdigest()
        request.add_header("X-Ng-Device-Id", device_id)
        request.add_header("X-Ng-User-Id", user_id)
        request.add_header("X-Ng-Gateway-Proxy", "1")
        request.add_header("X-Ng-Gateway-Ts", timestamp)
        request.add_header("X-Ng-Gateway-Nonce", nonce)
        request.add_header("X-Ng-Gateway-Sig", signature)
        for source_key, target_key in (
            ("user_role", "X-Ng-User-Role"),
            ("user_capabilities", "X-Ng-User-Capabilities"),
            ("user_scopes", "X-Ng-User-Scopes"),
        ):
            value = str(context.get(source_key) or "").strip()
            if value:
                request.add_header(target_key, value)
    if cookie and not use_gateway_identity:
        request.add_header("Cookie", cookie)
    if authorization and not use_gateway_identity:
        request.add_header("Authorization", authorization)
    try:
        with urlopen(request, timeout=600) as response:
            response_body = response.read().decode("utf-8")
    except HTTPError as exc:
        response_body = exc.read().decode("utf-8", errors="replace")
        log_adapter(
            "runtime_capability_upstream_http_error",
            request_id=request_id,
            capability_id=capability_id,
            status=exc.code,
            body_preview=response_body[:240],
        )
        raise RuntimeError(f"NAS capability invocation failed: HTTP {exc.code} {response_body}") from exc
    except Exception as exc:
        log_adapter(
            "runtime_capability_upstream_error",
            request_id=request_id,
            capability_id=capability_id,
            error_type=type(exc).__name__,
        )
        raise RuntimeError(f"NAS capability invocation failed: {exc}") from exc
    data = json.loads(response_body or "{}")
    if not isinstance(data, dict):
        raise RuntimeError("NAS capability response must be a JSON object")
    return data


def run_hermes(prompt: str, owner_id: str, session_id: str, request_id: str) -> str:
    temp_home: tempfile.TemporaryDirectory[str] | None = None
    if session_id:
        hermes_home = persistent_hermes_home(owner_id, session_id)
    else:
        temp_home = transient_hermes_home()
        hermes_home = Path(temp_home.name)
    env = os.environ.copy()
    env["HERMES_HOME"] = str(hermes_home)
    env["NAS_BRIDGE_REQUEST_ID"] = request_id
    env.pop("API_SERVER_KEY", None)
    command = [
        "/opt/hermes/.venv/bin/hermes",
        "-z",
        prompt,
        "--accept-hooks",
    ]
    try:
        completed = subprocess.run(
            command,
            cwd=os.environ.get("NAS_HERMES_WORKSPACE_DIR", "/workspace"),
            check=False,
            capture_output=True,
            text=True,
            timeout=HERMES_COMMAND_TIMEOUT_SECONDS,
            env=env,
        )
    finally:
        if temp_home is not None:
            temp_home.cleanup()
    if completed.returncode != 0:
        stderr = completed.stderr.strip()
        stdout = completed.stdout.strip()
        raise RuntimeError(stderr or stdout or f"hermes exited with {completed.returncode}")
    return completed.stdout.strip()


class HermesApiHandler(BaseHTTPRequestHandler):
    server_version = "NasHermesApiAdapter/1.0"

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        if self.path == "/health":
            self.write_json(HTTPStatus.OK, response_payload(AdapterStatus.OK, "ready"))
            return
        if parsed.path == "/v1/models":
            model_name = os.environ.get("API_SERVER_MODEL_NAME", DEFAULT_MODEL_NAME)
            self.write_json(
                HTTPStatus.OK,
                {
                    "object": "list",
                    "data": [
                        {
                            "id": model_name,
                            "object": "model",
                            "created": 0,
                            "owned_by": "nas-hermes-agent-runtime",
                        }
                    ],
                },
            )
            return
        if parsed.path == "/v1/capabilities":
            try:
                self.write_json(HTTPStatus.OK, app_capabilities_payload())
            except Exception as exc:
                self.write_json(
                    HTTPStatus.INTERNAL_SERVER_ERROR,
                    response_payload(AdapterStatus.UPSTREAM_ERROR, str(exc)),
                )
            return
        if parsed.path == "/v1/sessions":
            owner_id = query_owner_id(parsed)
            self.write_json(HTTPStatus.OK, {"object": "list", "data": list_sessions(owner_id)})
            return
        if parsed.path.startswith("/v1/sessions/"):
            owner_id = query_owner_id(parsed)
            session_id = normalize_session_id(parsed.path.rsplit("/", 1)[-1])
            session = get_session(owner_id, session_id)
            if session is None:
                self.write_json(
                    HTTPStatus.NOT_FOUND,
                    response_payload(AdapterStatus.NOT_FOUND, "session not found"),
                )
                return
            self.write_json(HTTPStatus.OK, session)
            return
        self.write_json(
            HTTPStatus.NOT_FOUND,
            response_payload(AdapterStatus.NOT_FOUND, "endpoint not found"),
        )

    def do_POST(self) -> None:
        parsed = urlparse(self.path)
        if parsed.path.startswith("/v1/nas/runtime-capabilities/") and parsed.path.endswith("/invoke"):
            self.handle_runtime_capability_invoke(parsed.path)
            return
        if self.path != "/v1/chat/completions":
            self.write_json(
                HTTPStatus.NOT_FOUND,
                response_payload(AdapterStatus.NOT_FOUND, "endpoint not found"),
            )
            return
        if not self.is_authorized():
            self.write_json(
                HTTPStatus.UNAUTHORIZED,
                response_payload(AdapterStatus.UNAUTHORIZED, "unauthorized"),
            )
            return
        try:
            payload = self.read_json_body()
            incoming_messages = normalize_messages(payload)
            session_id = session_id_from_request(payload, self.headers)
            owner_id = session_owner_from_request(payload, self.headers)
            reset = should_reset_session(payload, self.headers)
            request_id = create_bridge_context(self.headers)
            if reset and session_id:
                reset_session_home(owner_id, session_id)
            effective_messages = compose_effective_messages(owner_id, session_id, incoming_messages, reset)
            direct_answer = maybe_handle_direct_artifact_generation(effective_messages, request_id)
            if direct_answer is None:
                direct_answer = maybe_handle_direct_skill_install(effective_messages, owner_id, session_id)
            if direct_answer is not None:
                answer = direct_answer
                tool_results = bridge_tool_results(request_id)
            else:
                prompt = render_prompt(effective_messages)
                answer = run_hermes(prompt, owner_id, session_id, request_id)
                tool_results = bridge_tool_results(request_id)
            save_session_messages(owner_id, session_id, effective_messages, answer)
        except ValueError as exc:
            self.write_json(
                HTTPStatus.BAD_REQUEST,
                response_payload(AdapterStatus.BAD_REQUEST, str(exc)),
            )
            return
        except Exception as exc:
            self.write_json(
                HTTPStatus.INTERNAL_SERVER_ERROR,
                response_payload(AdapterStatus.UPSTREAM_ERROR, str(exc)),
            )
            return

        response = {
            "id": f"chatcmpl-hermes-{int(time.time())}",
            "object": "chat.completion",
            "created": int(time.time()),
            "model": os.environ.get("API_SERVER_MODEL_NAME", DEFAULT_MODEL_NAME),
            "choices": [
                {
                    "index": 0,
                    "message": {"role": "assistant", "content": answer},
                    "finish_reason": "stop",
                }
            ],
            "usage": {
                "prompt_tokens": 0,
                "completion_tokens": 0,
                "total_tokens": 0,
            },
            "nexusgen_tool_results": tool_results,
            "hermes_session_id": session_id,
            "hermes_owner_id": owner_id,
        }
        self.write_json(HTTPStatus.OK, response)

    def handle_runtime_capability_invoke(self, path: str) -> None:
        request_id = str(self.headers.get(BRIDGE_CONTEXT_HEADER, "") or "")
        prefix = "/v1/nas/runtime-capabilities/"
        suffix = "/invoke"
        capability_id = path[len(prefix):-len(suffix)].strip("/")
        log_adapter(
            "runtime_capability_invoke_received",
            has_request_id=bool(request_id),
            request_id=request_id,
            capability_id=capability_id,
        )
        if not request_id or not capability_id:
            self.write_json(
                HTTPStatus.BAD_REQUEST,
                response_payload(AdapterStatus.BAD_REQUEST, "bridge request id and capability id are required"),
            )
            return
        try:
            payload = self.read_json_body()
            result = invoke_runtime_capability(request_id, capability_id, payload)
            remember_tool_result(request_id, capability_id, result)
        except PermissionError as exc:
            log_adapter(
                "runtime_capability_invoke_unauthorized",
                request_id=request_id,
                capability_id=capability_id,
            )
            self.write_json(
                HTTPStatus.UNAUTHORIZED,
                response_payload(AdapterStatus.UNAUTHORIZED, str(exc)),
            )
            return
        except ValueError as exc:
            self.write_json(
                HTTPStatus.BAD_REQUEST,
                response_payload(AdapterStatus.BAD_REQUEST, str(exc)),
            )
            return
        except Exception as exc:
            self.write_json(
                HTTPStatus.INTERNAL_SERVER_ERROR,
                response_payload(AdapterStatus.UPSTREAM_ERROR, str(exc)),
            )
            return
        self.write_json(HTTPStatus.OK, result)

    def is_authorized(self) -> bool:
        expected_key = os.environ.get("API_SERVER_KEY", "")
        if not expected_key:
            return True
        authorization = self.headers.get("Authorization", "")
        return authorization == f"Bearer {expected_key}"

    def read_json_body(self) -> dict[str, Any]:
        content_length = int(self.headers.get("Content-Length", "0"))
        if content_length <= 0:
            raise ValueError("request body is empty")
        raw_body = self.rfile.read(content_length)
        payload = json.loads(raw_body.decode("utf-8"))
        if not isinstance(payload, dict):
            raise ValueError("request body must be a JSON object")
        return payload

    def write_json(self, status_code: HTTPStatus, payload: dict[str, Any]) -> None:
        encoded = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status_code)
        self.send_header("Content-Type", JSON_CONTENT_TYPE)
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)

    def log_message(self, format: str, *args: Any) -> None:
        return


def main() -> None:
    server = ThreadingHTTPServer((API_SERVER_HOST, API_SERVER_PORT), HermesApiHandler)
    server.serve_forever()


if __name__ == "__main__":
    main()
