#!/usr/bin/env python3
from __future__ import annotations

import json
import base64
import errno
import hmac
import hashlib
import os
import signal
import shutil
import subprocess
import tempfile
import threading
import time
import uuid
from collections import deque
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
HERMES_PROMPT_MAX_CHARS = 36_000
HERMES_PROMPT_MESSAGE_MAX_CHARS = 6_000
HERMES_SESSION_MESSAGE_MAX_CHARS = 6_000
HERMES_COMMAND_TIMEOUT_SECONDS = 600
HERMES_COMMAND_MAX_CONCURRENCY = 1
HERMES_COMMAND_QUEUE_TIMEOUT_SECONDS = 20
HERMES_USER_RUN_MAX_CONCURRENCY = 1
HERMES_USER_RUN_BUSY_WAIT_SECONDS = 0
HERMES_CANCEL_OWNER_DRAIN_SECONDS = 8
HERMES_CANCEL_GLOBAL_DRAIN_SECONDS = 2
ACP_REQUEST_TIMEOUT_SECONDS = 60
ACP_PROMPT_TIMEOUT_SECONDS = HERMES_COMMAND_TIMEOUT_SECONDS
ACP_PROCESS_START_TIMEOUT_SECONDS = 60
HERMES_CHAT_RUN_RETENTION_LIMIT = 200
API_SERVER_HOST = "0.0.0.0"
API_SERVER_PORT = 8642
BRIDGE_CONTEXT_TTL_SECONDS = 240
BRIDGE_CONTEXT_HEADER = "X-Nas-Bridge-Request-Id"
ACP_OWNER_CONTEXT_HEADER = "X-Nas-Acp-Owner-Id"
ACP_MCP_SERVER_NAME = "nexusgen"
LOCAL_ARTIFACT_SCAN_MTIME_SKEW_SECONDS = 2
LOCAL_ARTIFACT_BASE_HOME_MAX_DEPTH = 1
LOCAL_ARTIFACT_RUNTIME_MAX_DEPTH = 6
LOCAL_ARTIFACT_MAX_FILES = 12
LOCAL_ARTIFACT_MAX_TOTAL_BYTES = 32 * 1024 * 1024
ACP_RECENT_STDERR_LIMIT = 120
PROMPT_SCOPE_SEED_CONTEXT = 1
PROMPT_SCOPE_CURRENT_TURN = 2
RUNTIME_JOB_WORKER_POLL_SECONDS = 1
RUNTIME_JOB_GIT_TIMEOUT_SECONDS = 900
RUNTIME_JOB_MAX_SKILL_FILES = 4096
RUNTIME_JOB_MAX_SKILL_BYTES = 256 * 1024 * 1024
LOCAL_ARTIFACT_EXTENSIONS = {
    ".avif",
    ".bmp",
    ".doc",
    ".docx",
    ".gif",
    ".htm",
    ".html",
    ".jpeg",
    ".jpg",
    ".m4v",
    ".markdown",
    ".md",
    ".mov",
    ".mp4",
    ".pdf",
    ".png",
    ".ppt",
    ".pptx",
    ".webm",
    ".webp",
    ".zip",
}
SYSTEM_API_BASE_URL = os.environ.get("NAS_SYSTEM_API_BASE_URL", "http://nas-host-gateway:3000").rstrip("/")
APP_MANIFEST_PATH = Path(os.environ.get("NAS_HERMES_APP_MANIFEST_PATH", "/opt/nas/hermes-app-manifest.json"))
NEXUSGEN_TOOL_RESULT_ITEM_LIMIT = 20
NAS_RUNTIME_INSTRUCTION = (
    "system: NexusGen runtime instruction: Hermes is the primary autonomous "
    "agent engine for this turn. Use Hermes skills, plugins, code execution, "
    "and bounded workspace files when that is the best way to complete the "
    "task. NexusGen MCP tools are platform extensions for audited NAS file "
    "access, local AI capabilities, and draft artifact import; they are not a "
    "replacement for Hermes skills. "
    "When a NexusGen MCP document or image tool is a better fit, call it with "
    "complete structured data. Word and PDF requests must include meaningful "
    "content or sections, never only title, subtitle, theme, outline, or "
    "placeholder text. "
    "HTML/H5/webpage deliverables may be produced by Hermes plugins, code, or "
    "NexusGen MCP tools. Do not place a large generated HTML document inside a "
    "single tool-call argument; write it inside the bounded Hermes workspace "
    "or use a structured page-generation tool. Finished workspace artifacts "
    "will be imported by NexusGen for preview, download, and manual save. "
    "Do not call image generation first unless the user explicitly asks to generate images or visual assets. "
    "When the user asks to find, list, open, read, summarize, or use NAS library "
    "files, use NexusGen-provided search results from the current turn, or call "
    "the NexusGen MCP file tools. Do not answer NAS library search requests by "
    "scanning /workspace or other container-local paths; /workspace is only for "
    "temporary Hermes-generated artifacts. Use "
    "mcp_nexusgen_searchLibrary to locate user-visible files, then "
    "mcp_nexusgen_readLocalFile, mcp_nexusgen_readLocalFileChunk, "
    "mcp_nexusgen_summarizeLocalFileChunk, or "
    "mcp_nexusgen_reduceLocalFileSummaries to read through the audited "
    "NexusGen file gateway. "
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
    "For slow runtime operations such as Hermes skill installation from Git, "
    "repository cloning, dependency installation, or package downloads, use "
    "the NexusGen runtime job tools when they are exposed. Do not run those "
    "slow operations synchronously inside the main agent turn. "
    "Do not present /workspace paths, local container paths, or job IDs as final "
    "deliverables. After a NexusGen runtime tool returns a generated artifact or "
    "draft file, summarize that the draft is ready for preview, download, and "
    "manual save in NexusGen. If a NexusGen capability is unavailable, report that "
    "capability issue directly and do not recommend FAL, Nous Portal, external "
    "providers, or provider API keys."
)


def compact_nexusgen_result_item(item: Any) -> dict[str, Any]:
    if not isinstance(item, dict):
        return {"value": str(item)[:200]}
    keys = [
        "id", "name", "filename", "originalName", "path", "size", "mimeType",
        "extension", "updatedAt", "isDirectory", "thumbnailPath", "previewPath",
        "downloadPath", "resourceType", "mediaType", "similarity", "artifactId",
        "label", "kind", "previewUrl", "pdfPreviewUrl", "downloadUrl", "saveUrl",
    ]
    return {key: item.get(key) for key in keys if item.get(key) is not None}


def compact_nexusgen_tool_result(result: Any) -> Any:
    if not isinstance(result, dict):
        return result
    compacted = dict(result)
    for key in ["aiSummary", "extractedText", "content", "imageBase64"]:
        compacted.pop(key, None)
    has_structured_ui = isinstance(compacted.get("uiPayload"), dict) or isinstance(compacted.get("generatedArtifacts"), dict)
    if isinstance(compacted.get("files"), list):
        if has_structured_ui:
            compacted.pop("files", None)
        else:
            compacted["files"] = [
                compact_nexusgen_result_item(item)
                for item in compacted["files"][:NEXUSGEN_TOOL_RESULT_ITEM_LIMIT]
            ]
    if isinstance(compacted.get("items"), list):
        if has_structured_ui or isinstance(compacted.get("files"), list):
            compacted.pop("items", None)
        else:
            compacted["items"] = [
                compact_nexusgen_result_item(item)
                for item in compacted["items"][:NEXUSGEN_TOOL_RESULT_ITEM_LIMIT]
            ]
    generated = compacted.get("generatedArtifacts")
    if isinstance(generated, dict) and isinstance(generated.get("items"), list):
        next_generated = dict(generated)
        next_generated["items"] = [
            compact_nexusgen_result_item(item)
            for item in generated["items"][:NEXUSGEN_TOOL_RESULT_ITEM_LIMIT]
        ]
        compacted["generatedArtifacts"] = next_generated
    ui_payload = compacted.get("uiPayload")
    if isinstance(ui_payload, dict) and isinstance(ui_payload.get("items"), list):
        next_ui = dict(ui_payload)
        next_ui["items"] = [
            compact_nexusgen_result_item(item)
            for item in ui_payload["items"][:NEXUSGEN_TOOL_RESULT_ITEM_LIMIT]
        ]
        compacted["uiPayload"] = next_ui
    return compacted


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


class RuntimeBusyError(RuntimeError):
    pass


class RuntimeDataMountError(RuntimeError):
    pass


class RuntimeBridgeAuthError(RuntimeError):
    pass


class RuntimeDrainScope:
    NONE = 0
    OWNER = 1
    GLOBAL = 2


class HermesAnswerStatus:
    OK = 0
    UPSTREAM_BUSY = 1


class CapabilityKind:
    TOOL = 1
    SKILL = 2
    SKILL_SOURCE = 3


class RuntimeJobKind:
    HERMES_GIT_SKILL_INSTALL = 1


class RuntimeJobStatus:
    QUEUED = 1
    RUNNING = 2
    SUCCEEDED = 3
    FAILED = 4


class HermesRuntimeProtocol:
    ACP = 1
    CLI = 2


HERMES_RUNTIME_PROTOCOL = HermesRuntimeProtocol.ACP


class ChatRunStatus:
    QUEUED = 1
    RUNNING = 2
    SUCCEEDED = 3
    FAILED = 4
    CANCELLED = 5


class ChatRunErrorKind:
    NONE = 0
    BUSY = 1
    BAD_REQUEST = 2
    UPSTREAM = 3
    CANCELLED = 4
    AUTH = 5


session_lock = threading.Lock()
bridge_context_lock = threading.Lock()
runtime_job_lock = threading.Lock()
runtime_job_condition = threading.Condition(runtime_job_lock)
chat_run_lock = threading.Lock()
bridge_contexts: dict[str, dict[str, Any]] = {}
active_acp_bridge_contexts: dict[str, str] = {}
hermes_command_semaphore = threading.BoundedSemaphore(HERMES_COMMAND_MAX_CONCURRENCY)
user_run_lock = threading.Lock()
user_run_semaphores: dict[str, threading.BoundedSemaphore] = {}
acp_process_lock = threading.Lock()
acp_owner_processes: dict[str, "AcpProcess"] = {}
active_chat_run_executions: dict[str, dict[str, Any]] = {}
cancel_drain_lock = threading.Lock()
owner_cancel_drain_until: dict[str, float] = {}
global_cancel_drain_until = 0.0


def session_store_path() -> Path:
    return Path(os.environ.get("HERMES_HOME", "/opt/data")) / "adapter-sessions.json"


def runtime_job_store_path() -> Path:
    return base_hermes_home() / "adapter-runtime-jobs.json"


def chat_run_store_path() -> Path:
    return base_hermes_home() / "adapter-chat-runs.json"


def base_hermes_home() -> Path:
    return Path(os.environ.get("HERMES_HOME", "/opt/data"))


def adapter_session_home_root() -> Path:
    return base_hermes_home() / "adapter-session-homes"


def is_transport_endpoint_error(exc: BaseException) -> bool:
    if isinstance(exc, OSError) and exc.errno == errno.ENOTCONN:
        return True
    return "Transport endpoint is not connected" in str(exc)


def assert_hermes_home_available(request_id: str = "") -> None:
    home = base_hermes_home()
    probe = home / f".adapter-data-healthcheck.{os.getpid()}"
    try:
        home.mkdir(parents=True, exist_ok=True)
        home.stat()
        probe.write_text("ok\n", encoding="utf-8")
        probe.unlink(missing_ok=True)
    except OSError as exc:
        try:
            probe.unlink(missing_ok=True)
        except OSError:
            pass
        if is_transport_endpoint_error(exc):
            log_adapter(
                "hermes_data_mount_unavailable",
                request_id=request_id,
                path=str(home),
                errno=errno.ENOTCONN,
            )
            raise RuntimeDataMountError("DATA_MOUNT_UNAVAILABLE") from exc
        raise


def adapter_acp_home_root() -> Path:
    return base_hermes_home() / "adapter-acp-homes"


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


def user_run_key(owner_id: str) -> str:
    return normalize_owner_id(owner_id)


def user_run_semaphore(owner_id: str) -> threading.BoundedSemaphore:
    key = user_run_key(owner_id)
    with user_run_lock:
        semaphore = user_run_semaphores.get(key)
        if semaphore is None:
            semaphore = threading.BoundedSemaphore(HERMES_USER_RUN_MAX_CONCURRENCY)
            user_run_semaphores[key] = semaphore
        return semaphore


def mark_cancel_drain(owner_id: str) -> None:
    global global_cancel_drain_until
    now = time.time()
    owner_key = user_run_key(owner_id)
    with cancel_drain_lock:
        owner_cancel_drain_until[owner_key] = max(
            owner_cancel_drain_until.get(owner_key, 0.0),
            now + HERMES_CANCEL_OWNER_DRAIN_SECONDS,
        )
        global_cancel_drain_until = max(
            global_cancel_drain_until,
            now + HERMES_CANCEL_GLOBAL_DRAIN_SECONDS,
        )


def cancel_drain_remaining(owner_id: str) -> tuple[int, float]:
    global global_cancel_drain_until
    now = time.time()
    owner_key = user_run_key(owner_id)
    with cancel_drain_lock:
        expired_owner_keys = [
            key for key, until in owner_cancel_drain_until.items()
            if until <= now
        ]
        for key in expired_owner_keys:
            owner_cancel_drain_until.pop(key, None)
        if global_cancel_drain_until <= now:
            global_cancel_drain_until = 0.0
        owner_remaining = max(owner_cancel_drain_until.get(owner_key, 0.0) - now, 0.0)
        global_remaining = max(global_cancel_drain_until - now, 0.0)
    if owner_remaining > 0:
        return RuntimeDrainScope.OWNER, owner_remaining
    if global_remaining > 0:
        return RuntimeDrainScope.GLOBAL, global_remaining
    return RuntimeDrainScope.NONE, 0.0


def assert_cancel_drain_allows_run(owner_id: str, request_id: str) -> None:
    scope, remaining = cancel_drain_remaining(owner_id)
    if scope == RuntimeDrainScope.NONE:
        return
    log_adapter(
        "hermes_cancel_drain_active",
        request_id=request_id,
        owner_id=user_run_key(owner_id),
        scope=scope,
        remaining_seconds=round(remaining, 3),
    )
    raise RuntimeBusyError("Hermes runtime is finishing cleanup from an interrupted task. Please retry shortly.")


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


def link_or_copy_runtime_dir(source_home: Path, target_home: Path, directory_name: str) -> None:
    source_dir = source_home / directory_name
    target_dir = target_home / directory_name
    if not source_dir.is_dir() or target_dir.exists():
        return
    try:
        target_dir.symlink_to(source_dir, target_is_directory=True)
    except OSError:
        shutil.copytree(source_dir, target_dir, symlinks=True)


def copy_acp_home_seed(source_home: Path, target_home: Path) -> None:
    target_home.mkdir(parents=True, exist_ok=True)
    for file_name in ("config.yaml", ".env", "SOUL.md", "channel_directory.json"):
        source = source_home / file_name
        if source.is_file():
            shutil.copy2(source, target_home / file_name)
    for directory_name in ("skills", "plugins"):
        link_or_copy_runtime_dir(source_home, target_home, directory_name)


def persistent_acp_home(owner_id: str, session_id: str = "") -> Path:
    home = adapter_acp_home_root() / normalize_owner_id(owner_id) / (normalize_session_id(session_id) or "_default")
    marker = home / ".adapter-acp-home-ready"
    if not marker.exists():
        copy_acp_home_seed(base_hermes_home(), home)
        marker.write_text(str(int(time.time())), encoding="utf-8")
    return home


def persistent_hermes_home(owner_id: str, session_id: str) -> Path:
    home = adapter_session_home_root() / owner_id / session_id
    marker = home / ".adapter-home-ready"
    try:
        if not marker.exists():
            copy_home_seed(base_hermes_home(), home)
            marker.write_text(str(int(time.time())), encoding="utf-8")
    except OSError as exc:
        if is_transport_endpoint_error(exc):
            log_adapter("hermes_data_mount_unavailable", path=str(home), errno=errno.ENOTCONN)
            raise RuntimeDataMountError("DATA_MOUNT_UNAVAILABLE") from exc
        raise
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


def truncate_text_for_context(value: str, max_chars: int) -> str:
    text = str(value or "")
    if len(text) <= max_chars:
        return text
    return f"{text[:max_chars]}\n\n[上下文过长，已截断]"


def message_context_chars(message: dict[str, str]) -> int:
    return len(str(message.get("role") or "")) + len(str(message.get("content") or ""))


def compact_messages_for_prompt(messages: list[dict[str, str]]) -> list[dict[str, str]]:
    remaining = max(1, HERMES_PROMPT_MAX_CHARS - len(NAS_RUNTIME_INSTRUCTION))
    kept: list[dict[str, str]] = []
    for message in reversed(messages):
        content = truncate_text_for_context(
            str(message.get("content") or ""),
            HERMES_PROMPT_MESSAGE_MAX_CHARS,
        )
        candidate = {"role": str(message.get("role") or "user"), "content": content}
        estimated = message_context_chars(candidate)
        if kept and estimated > remaining:
            continue
        if estimated > remaining:
            candidate["content"] = truncate_text_for_context(content, max(512, remaining - 32))
            estimated = message_context_chars(candidate)
        remaining -= estimated
        kept.append(candidate)
        if remaining <= 0:
            break
    kept.reverse()
    return kept


def compact_messages_for_session_store(messages: list[dict[str, str]]) -> list[dict[str, str]]:
    normalized: list[dict[str, str]] = []
    for message in messages[-MAX_SESSION_MESSAGES:]:
        role = str(message.get("role") or "user")
        content = truncate_text_for_context(
            str(message.get("content") or ""),
            HERMES_SESSION_MESSAGE_MAX_CHARS,
        )
        if content:
            normalized.append({"role": role, "content": content})
    return normalized[-MAX_SESSION_MESSAGES:]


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


def normalize_optional_messages(value: Any) -> list[dict[str, str]]:
    if not isinstance(value, list):
        return []
    messages = [
        message for message in (normalize_message(item) for item in value)
        if message is not None
    ]
    return messages


def current_turn_messages_from_request(payload: dict[str, Any]) -> list[dict[str, str]]:
    messages = normalize_optional_messages(payload.get("current_turn_messages"))
    if messages:
        return messages
    metadata = payload.get("metadata")
    if isinstance(metadata, dict):
        messages = normalize_optional_messages(metadata.get("currentTurnMessages"))
        if messages:
            return messages
        messages = normalize_optional_messages(metadata.get("current_turn_messages"))
        if messages:
            return messages
    return []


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
    if isinstance(metadata, dict):
        if metadata.get("reset_session") is True:
            return True
        if metadata.get("resetSession") is True:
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
    explicit = normalize_owner_id(headers.get("X-Hermes-Client-Id", ""))
    if explicit != "default":
        return explicit
    token_claims = jwt_claims_from_authorization(
        normalize_user_authorization(str(headers.get("X-Nas-User-Authorization", "") or ""))
    )
    explicit = normalize_owner_id(
        headers.get("X-Ng-User-Id", "")
        or headers.get("X-NAS-User-Id", "")
        or token_claims.get("userId")
        or token_claims.get("sub")
        or ""
    )
    return explicit


def query_owner_id(parsed: Any) -> str:
    values = parse_qs(parsed.query or "")
    return normalize_owner_id((values.get("owner_id") or values.get("client_id") or ["default"])[0])


def reset_session_home(owner_id: str, session_id: str) -> None:
    home = adapter_session_home_root() / owner_id / session_id
    if home.exists():
        shutil.rmtree(home, ignore_errors=True)
    with session_lock:
        store = read_session_store()
        key = session_store_key(owner_id, session_id)
        raw_session = store["sessions"].get(key)
        if isinstance(raw_session, dict):
            raw_session.pop("acp_session_id", None)
            raw_session["updated_at"] = int(time.time())
            write_session_store(store)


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
    next_messages = compact_messages_for_session_store(
        messages + [{"role": "assistant", "content": answer}]
    )
    with session_lock:
        store = read_session_store()
        key = session_store_key(owner_id, session_id)
        previous = store["sessions"].get(key, {})
        if not isinstance(previous, dict):
            previous = {}
        next_session = dict(previous)
        next_session.update({
            "owner_id": owner_id,
            "title": previous.get("title") or session_title(next_messages),
            "messages": next_messages,
            "updated_at": int(time.time()),
        })
        store["sessions"][key] = next_session
        write_session_store(store)


def acp_session_id_for(owner_id: str, session_id: str) -> str:
    if not session_id:
        return ""
    with session_lock:
        store = read_session_store()
        raw_session = store["sessions"].get(session_store_key(owner_id, session_id), {})
        if not isinstance(raw_session, dict) or raw_session.get("owner_id") != owner_id:
            return ""
        return normalize_session_id(raw_session.get("acp_session_id"))


def save_acp_session_id(owner_id: str, session_id: str, acp_session_id: str) -> None:
    if not session_id or not acp_session_id:
        return
    with session_lock:
        store = read_session_store()
        key = session_store_key(owner_id, session_id)
        previous = store["sessions"].get(key, {})
        if not isinstance(previous, dict):
            previous = {}
        previous["owner_id"] = owner_id
        previous["acp_session_id"] = normalize_session_id(acp_session_id)
        previous["updated_at"] = int(time.time())
        store["sessions"][key] = previous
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


def read_runtime_job_store() -> dict[str, Any]:
    path = runtime_job_store_path()
    if not path.exists():
        return {"schema_version": 1, "jobs": {}}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return {"schema_version": 1, "jobs": {}}
    if not isinstance(data, dict) or not isinstance(data.get("jobs"), dict):
        return {"schema_version": 1, "jobs": {}}
    return data


def write_runtime_job_store(data: dict[str, Any]) -> None:
    path = runtime_job_store_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = path.with_suffix(".json.tmp")
    tmp_path.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp_path.replace(path)


def read_chat_run_store() -> dict[str, Any]:
    path = chat_run_store_path()
    if not path.exists():
        return {"schema_version": 1, "runs": {}}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return {"schema_version": 1, "runs": {}}
    if not isinstance(data, dict) or not isinstance(data.get("runs"), dict):
        return {"schema_version": 1, "runs": {}}
    return data


def write_chat_run_store(data: dict[str, Any]) -> None:
    runs = data.get("runs")
    if isinstance(runs, dict) and len(runs) > HERMES_CHAT_RUN_RETENTION_LIMIT:
        ordered = sorted(
            (
                run for run in runs.values()
                if isinstance(run, dict)
            ),
            key=lambda item: int(item.get("updatedAt") or item.get("createdAt") or 0),
            reverse=True,
        )
        data["runs"] = {
            str(item.get("id")): item
            for item in ordered[:HERMES_CHAT_RUN_RETENTION_LIMIT]
            if str(item.get("id") or "")
        }
    path = chat_run_store_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = path.with_suffix(".json.tmp")
    tmp_path.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp_path.replace(path)


def public_chat_run(run: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": str(run.get("id") or ""),
        "status": int(run.get("status") or 0),
        "ownerId": str(run.get("ownerId") or ""),
        "sessionId": str(run.get("sessionId") or ""),
        "createdAt": int(run.get("createdAt") or 0),
        "updatedAt": int(run.get("updatedAt") or 0),
        "errorKind": int(run.get("errorKind") or ChatRunErrorKind.NONE),
        "error": str(run.get("error") or ""),
        "response": run.get("response") if isinstance(run.get("response"), dict) else None,
    }


def chat_run_by_id(run_id: str) -> dict[str, Any] | None:
    normalized = normalize_session_id(run_id)
    if not normalized:
        return None
    with chat_run_lock:
        run = read_chat_run_store()["runs"].get(normalized)
        return public_chat_run(run) if isinstance(run, dict) else None


def chat_run_status(run_id: str) -> int:
    normalized = normalize_session_id(run_id)
    if not normalized:
        return 0
    with chat_run_lock:
        run = read_chat_run_store()["runs"].get(normalized)
        if not isinstance(run, dict):
            return 0
        return int(run.get("status") or 0)


def chat_run_is_cancelled(run_id: str) -> bool:
    return chat_run_status(run_id) == ChatRunStatus.CANCELLED


def update_chat_run(run_id: str, fields: dict[str, Any]) -> None:
    with chat_run_lock:
        store = read_chat_run_store()
        run = store["runs"].get(run_id)
        if not isinstance(run, dict):
            return
        run.update(fields)
        run["updatedAt"] = int(time.time())
        store["runs"][run_id] = run
        write_chat_run_store(store)


def cancel_chat_run(run_id: str, reason: str) -> dict[str, Any] | None:
    normalized = normalize_session_id(run_id)
    if not normalized:
        return None
    execution: dict[str, Any] | None = None
    with chat_run_lock:
        store = read_chat_run_store()
        run = store["runs"].get(normalized)
        if not isinstance(run, dict):
            return None
        if int(run.get("status") or 0) not in {ChatRunStatus.SUCCEEDED, ChatRunStatus.FAILED, ChatRunStatus.CANCELLED}:
            run.update({
                "status": ChatRunStatus.CANCELLED,
                "errorKind": ChatRunErrorKind.CANCELLED,
                "error": reason,
                "response": None,
                "updatedAt": int(time.time()),
            })
            store["runs"][normalized] = run
            write_chat_run_store(store)
        execution = active_chat_run_executions.pop(normalized, None)
        public_run = public_chat_run(run)

    if isinstance(execution, dict):
        owner_id = normalize_owner_id(execution.get("owner_id"))
        mark_cancel_drain(owner_id)
        clear_active_acp_bridge_context(owner_id, str(execution.get("request_id") or ""))
        stop_acp_process_for_owner(owner_id)
    log_adapter("chat_run_cancelled", run_id=normalized)
    return public_run


def recover_chat_runs_after_restart() -> None:
    terminal_statuses = {ChatRunStatus.SUCCEEDED, ChatRunStatus.FAILED, ChatRunStatus.CANCELLED}
    recovered = 0
    with chat_run_lock:
        store = read_chat_run_store()
        now = int(time.time())
        for run in store["runs"].values():
            if not isinstance(run, dict):
                continue
            status = int(run.get("status") or 0)
            if status in terminal_statuses:
                continue
            run.update({
                "status": ChatRunStatus.FAILED,
                "errorKind": ChatRunErrorKind.UPSTREAM,
                "error": "Hermes adapter restarted before this task completed.",
                "response": None,
                "updatedAt": now,
            })
            recovered += 1
        if recovered:
            write_chat_run_store(store)
    if recovered:
        log_adapter("chat_runs_recovered_after_restart", count=recovered)


def public_runtime_job(job: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": str(job.get("id") or ""),
        "kind": int(job.get("kind") or 0),
        "status": int(job.get("status") or 0),
        "ownerId": str(job.get("ownerId") or ""),
        "createdAt": int(job.get("createdAt") or 0),
        "updatedAt": int(job.get("updatedAt") or 0),
        "message": str(job.get("message") or ""),
        "result": job.get("result") if isinstance(job.get("result"), dict) else None,
        "error": str(job.get("error") or ""),
    }


def runtime_job_by_id(job_id: str) -> dict[str, Any] | None:
    normalized = normalize_session_id(job_id)
    if not normalized:
        return None
    with runtime_job_lock:
        job = read_runtime_job_store()["jobs"].get(normalized)
        return public_runtime_job(job) if isinstance(job, dict) else None


def list_runtime_jobs(owner_id: str) -> list[dict[str, Any]]:
    with runtime_job_lock:
        jobs = [
            public_runtime_job(job)
            for job in read_runtime_job_store()["jobs"].values()
            if isinstance(job, dict) and normalize_owner_id(job.get("ownerId")) == normalize_owner_id(owner_id)
        ]
    jobs.sort(key=lambda item: int(item.get("createdAt") or 0), reverse=True)
    return jobs[:100]


def update_runtime_job(job_id: str, fields: dict[str, Any]) -> None:
    with runtime_job_condition:
        store = read_runtime_job_store()
        job = store["jobs"].get(job_id)
        if not isinstance(job, dict):
            return
        job.update(fields)
        job["updatedAt"] = int(time.time())
        store["jobs"][job_id] = job
        write_runtime_job_store(store)
        runtime_job_condition.notify_all()


def enqueue_runtime_job(request_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    context = bridge_context(request_id)
    if context is None:
        raise PermissionError("runtime job bridge context is missing or expired")
    kind = int(payload.get("kind") or 0)
    if kind != RuntimeJobKind.HERMES_GIT_SKILL_INSTALL:
        raise ValueError("unsupported runtime job kind")
    owner_id = normalize_owner_id(context.get("user_id"))
    now = int(time.time())
    job_id = f"rj_{uuid.uuid4().hex}"
    job = {
        "id": job_id,
        "kind": kind,
        "status": RuntimeJobStatus.QUEUED,
        "ownerId": owner_id,
        "createdAt": now,
        "updatedAt": now,
        "message": "runtime job queued",
        "args": payload.get("args") if isinstance(payload.get("args"), dict) else {},
    }
    with runtime_job_condition:
        store = read_runtime_job_store()
        store["jobs"][job_id] = job
        write_runtime_job_store(store)
        runtime_job_condition.notify_all()
    public_job = public_runtime_job(job)
    remember_runtime_job_result(request_id, public_job)
    log_adapter("runtime_job_enqueued", request_id=request_id, job_id=job_id, kind=kind, owner_id=owner_id)
    return public_job


def next_runtime_job_id() -> str:
    store = read_runtime_job_store()
    candidates = [
        job for job in store["jobs"].values()
        if isinstance(job, dict) and int(job.get("status") or 0) == RuntimeJobStatus.QUEUED
    ]
    candidates.sort(key=lambda item: int(item.get("createdAt") or 0))
    if not candidates:
        return ""
    return str(candidates[0].get("id") or "")


def github_tree_source(source_url: str, args: dict[str, Any]) -> tuple[str, str, str]:
    explicit_repo = str(args.get("repoUrl") or "").strip()
    explicit_ref = str(args.get("ref") or "").strip()
    explicit_path = str(args.get("path") or "").strip().strip("/")
    if explicit_repo:
        return explicit_repo, explicit_ref, explicit_path
    parsed = urlparse(source_url)
    if parsed.scheme not in {"http", "https"}:
        raise ValueError("Git skill source URL must use http or https")
    if parsed.netloc.casefold() != "github.com":
        return source_url, explicit_ref, explicit_path
    parts = [part for part in parsed.path.split("/") if part]
    if len(parts) >= 5 and parts[2] == "tree":
        repo_url = f"https://github.com/{parts[0]}/{parts[1]}.git"
        return repo_url, explicit_ref or parts[3], explicit_path or "/".join(parts[4:])
    if len(parts) >= 2:
        repo_url = f"https://github.com/{parts[0]}/{parts[1].removesuffix('.git')}.git"
        return repo_url, explicit_ref, explicit_path
    raise ValueError("GitHub URL must include owner and repository")


def assert_git_url_allowed(repo_url: str) -> None:
    parsed = urlparse(repo_url)
    if parsed.scheme not in {"http", "https"} or not parsed.netloc:
        raise ValueError("Git repository URL must use http or https")


def skill_tree_totals(root: Path) -> tuple[int, int]:
    file_count = 0
    byte_count = 0
    for current, dirs, files in os.walk(root):
        dirs[:] = [name for name in dirs if name not in {".git", "node_modules", "__pycache__", ".cache"}]
        for file_name in files:
            file_path = Path(current) / file_name
            try:
                stat = file_path.stat()
            except Exception:
                continue
            if not stat.st_size:
                continue
            file_count += 1
            byte_count += stat.st_size
            if file_count > RUNTIME_JOB_MAX_SKILL_FILES or byte_count > RUNTIME_JOB_MAX_SKILL_BYTES:
                return file_count, byte_count
    return file_count, byte_count


def install_git_skills(args: dict[str, Any]) -> dict[str, Any]:
    source_url = str(args.get("sourceUrl") or args.get("url") or "").strip()
    if not source_url and not args.get("repoUrl"):
        raise ValueError("sourceUrl or repoUrl is required")
    repo_url, ref, tree_path = github_tree_source(source_url, args)
    assert_git_url_allowed(repo_url)
    installed: list[str] = []
    with tempfile.TemporaryDirectory(prefix="hermes-runtime-job-", dir="/tmp") as temp_dir:
        repo_dir = Path(temp_dir) / "repo"
        command = ["git", "clone", "--depth", "1"]
        if ref:
            command.extend(["--branch", ref])
        command.extend([repo_url, str(repo_dir)])
        completed = subprocess.run(
            command,
            check=False,
            capture_output=True,
            text=True,
            timeout=RUNTIME_JOB_GIT_TIMEOUT_SECONDS,
        )
        if completed.returncode != 0:
            raise RuntimeError(completed.stderr.strip() or completed.stdout.strip() or "git clone failed")
        source_root = (repo_dir / tree_path).resolve() if tree_path else repo_dir.resolve()
        if not path_inside_root(source_root, repo_dir):
            raise ValueError("skill source path is outside repository")
        if not source_root.exists() or not source_root.is_dir():
            raise ValueError("skill source path does not exist")
        file_count, byte_count = skill_tree_totals(source_root)
        if file_count > RUNTIME_JOB_MAX_SKILL_FILES or byte_count > RUNTIME_JOB_MAX_SKILL_BYTES:
            raise ValueError("skill source exceeds runtime job limits")
        skill_dirs = sorted(path.parent for path in source_root.glob("**/SKILL.md") if path.is_file())
        if not skill_dirs:
            raise ValueError("skill source did not contain a SKILL.md")
        target_root = base_hermes_home() / "skills"
        target_root.mkdir(parents=True, exist_ok=True)
        for skill_dir in skill_dirs:
            skill_name = normalize_session_id(skill_dir.name)
            if not skill_name:
                continue
            target = target_root / skill_name
            if target.exists():
                shutil.rmtree(target)
            shutil.copytree(skill_dir, target, symlinks=False)
            installed.append(skill_name)
    return {
        "installedSkills": sorted(dict.fromkeys(installed)),
        "count": len(set(installed)),
    }


def execute_runtime_job(job_id: str) -> None:
    update_runtime_job(job_id, {"status": RuntimeJobStatus.RUNNING, "message": "runtime job running"})
    with runtime_job_lock:
        job = read_runtime_job_store()["jobs"].get(job_id)
    if not isinstance(job, dict):
        return
    try:
        kind = int(job.get("kind") or 0)
        args = job.get("args") if isinstance(job.get("args"), dict) else {}
        if kind == RuntimeJobKind.HERMES_GIT_SKILL_INSTALL:
            result = install_git_skills(args)
        else:
            raise ValueError("unsupported runtime job kind")
        update_runtime_job(job_id, {
            "status": RuntimeJobStatus.SUCCEEDED,
            "message": "runtime job succeeded",
            "result": result,
            "error": "",
        })
        log_adapter("runtime_job_succeeded", job_id=job_id, kind=kind)
    except Exception as exc:
        update_runtime_job(job_id, {
            "status": RuntimeJobStatus.FAILED,
            "message": "runtime job failed",
            "error": str(exc),
        })
        log_adapter("runtime_job_failed", job_id=job_id, error_type=type(exc).__name__)


def runtime_job_worker_loop() -> None:
    while True:
        with runtime_job_condition:
            job_id = next_runtime_job_id()
            if not job_id:
                runtime_job_condition.wait(timeout=RUNTIME_JOB_WORKER_POLL_SECONDS)
                continue
        execute_runtime_job(job_id)


def start_runtime_job_worker() -> None:
    with runtime_job_condition:
        store = read_runtime_job_store()
        changed = False
        for job in store["jobs"].values():
            if isinstance(job, dict) and int(job.get("status") or 0) == RuntimeJobStatus.RUNNING:
                job["status"] = RuntimeJobStatus.QUEUED
                job["updatedAt"] = int(time.time())
                changed = True
        if changed:
            write_runtime_job_store(store)
    worker = threading.Thread(target=runtime_job_worker_loop, name="runtime-job-worker", daemon=True)
    worker.start()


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


def create_bridge_context(headers: Any, ttl_seconds: int = BRIDGE_CONTEXT_TTL_SECONDS) -> str:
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
    gateway_secret = str(os.environ.get("GATEWAY_DEVICE_PROXY_SHARED_SECRET", "") or "")
    if not user_authorization and not (gateway_secret and user_id and device_id):
        log_adapter(
            "bridge_context_identity_missing",
            request_id=request_id,
            has_raw_user_authorization=bool(raw_user_authorization),
            has_user_id=bool(user_id),
            has_device_id=bool(device_id),
            has_gateway_secret=bool(gateway_secret),
        )
        raise RuntimeBridgeAuthError("Hermes MCP bridge identity is unavailable for this request.")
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
            "expires_at": time.time() + max(1, int(ttl_seconds)),
        }
    log_adapter(
        "bridge_context_created",
        request_id=request_id,
        has_user_authorization=bool(user_authorization),
        has_user_id=bool(user_id),
        has_gateway_identity=bool(user_id and device_id),
        has_gateway_secret=bool(gateway_secret),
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


def set_active_acp_bridge_context(owner_id: str, request_id: str) -> None:
    normalized_owner = normalize_owner_id(owner_id)
    normalized_request = normalize_session_id(request_id)
    if not normalized_owner or not normalized_request:
        return
    with bridge_context_lock:
        active_acp_bridge_contexts[normalized_owner] = normalized_request


def active_acp_bridge_request_id(owner_id: str) -> str:
    normalized_owner = normalize_owner_id(owner_id)
    if not normalized_owner:
        return ""
    with bridge_context_lock:
        request_id = active_acp_bridge_contexts.get(normalized_owner, "")
    return request_id if bridge_context(request_id) is not None else ""


def clear_active_acp_bridge_context(owner_id: str, request_id: str) -> None:
    normalized_owner = normalize_owner_id(owner_id)
    normalized_request = normalize_session_id(request_id)
    if not normalized_owner or not normalized_request:
        return
    with bridge_context_lock:
        if active_acp_bridge_contexts.get(normalized_owner, "") == normalized_request:
            active_acp_bridge_contexts.pop(normalized_owner, None)


def resolve_mcp_bridge_request_id(headers: Any) -> str:
    request_id = normalize_session_id(headers.get(BRIDGE_CONTEXT_HEADER, ""))
    owner_id = normalize_owner_id(headers.get(ACP_OWNER_CONTEXT_HEADER, ""))
    active_request_id = active_acp_bridge_request_id(owner_id)
    if active_request_id:
        if request_id and request_id != active_request_id:
            log_adapter(
                "mcp_bridge_request_rebound",
                request_id=request_id,
                active_request_id=active_request_id,
                owner_id=owner_id,
            )
        return active_request_id
    if bridge_context(request_id) is not None:
        return request_id
    return request_id


def add_bridge_auth_headers(request: Request, context: dict[str, Any], method: str, path: str) -> bool:
    cookie = str(context.get("cookie") or "")
    authorization = str(context.get("authorization") or "")
    gateway_secret = str(os.environ.get("GATEWAY_DEVICE_PROXY_SHARED_SECRET", "") or "")
    user_id = str(context.get("user_id") or "").strip()
    device_id = str(context.get("device_id") or "hermes-runtime").strip()
    use_gateway_identity = bool(gateway_secret and user_id and device_id)
    if use_gateway_identity:
        timestamp = str(int(time.time() * 1000))
        nonce = uuid.uuid4().hex
        sig_base = f"{device_id}|{timestamp}|{nonce}|{method}|{path}"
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
        return True
    if cookie:
        request.add_header("Cookie", cookie)
    if authorization:
        request.add_header("Authorization", authorization)
    return False


def mcp_response_has_auth_error(body: str) -> bool:
    try:
        payload = json.loads(body or "{}")
    except Exception:
        return False
    values: list[Any] = payload if isinstance(payload, list) else [payload]
    for item in values:
        if not isinstance(item, dict):
            continue
        error = item.get("error")
        if not isinstance(error, dict):
            error = item
        code = str(error.get("code") or "")
        message = str(error.get("message") or "")
        text = f"{code}\n{message}"
        if "AUTH_TOKEN_MISSING" in text or "AUTH_TOKEN_INVALID" in text or "PERMISSION_DENIED" in text:
            return True
    return False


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


def is_file_result_item(value: Any) -> bool:
    if not isinstance(value, dict):
        return False
    return bool(
        str(value.get("id") or "").strip()
        or str(value.get("path") or "").strip()
        or str(value.get("previewPath") or value.get("downloadPath") or "").strip()
    ) and bool(
        str(value.get("name") or value.get("originalName") or value.get("filename") or value.get("path") or "").strip()
    )


def file_result_items(result: dict[str, Any]) -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    for key in ("files", "items"):
        raw_items = result.get(key)
        if isinstance(raw_items, list):
            items.extend(item for item in raw_items if is_file_result_item(item))

    deduped: list[dict[str, Any]] = []
    seen: set[str] = set()
    for item in items:
        key = str(item.get("id") or item.get("path") or item.get("previewPath") or item.get("downloadPath") or "")
        if not key or key in seen:
            continue
        seen.add(key)
        deduped.append(item)
    return deduped


def is_client_visible_tool_result(result: dict[str, Any]) -> bool:
    if result.get("success") is False:
        return True
    ui_payload = result.get("uiPayload")
    if isinstance(ui_payload, dict) and isinstance(ui_payload.get("items"), list) and ui_payload["items"]:
        return True
    if generated_artifact_items(result):
        return True
    if file_result_items(result):
        return True
    return False


def is_local_artifact_path(path: Path) -> bool:
    return path.suffix.lower() in LOCAL_ARTIFACT_EXTENSIONS


def path_inside_root(path_value: Path, root: Path) -> bool:
    try:
        path_value.resolve().relative_to(root.resolve())
        return True
    except ValueError:
        return False
    except Exception:
        return False


def artifact_scan_roots(hermes_home: Path) -> list[tuple[Path, int]]:
    workspace = Path(os.environ.get("NAS_HERMES_WORKSPACE_DIR", "/workspace"))
    base_home = base_hermes_home()
    roots: list[tuple[Path, int]] = [
        (workspace, LOCAL_ARTIFACT_RUNTIME_MAX_DEPTH),
        (hermes_home, LOCAL_ARTIFACT_RUNTIME_MAX_DEPTH),
        (base_home, LOCAL_ARTIFACT_BASE_HOME_MAX_DEPTH),
    ]
    deduped: list[tuple[Path, int]] = []
    seen: set[str] = set()
    for root, depth in roots:
        try:
            key = str(root.resolve())
        except Exception:
            key = str(root)
        if key in seen:
            continue
        seen.add(key)
        deduped.append((root, depth))
    return deduped


def collect_local_artifact_paths(hermes_home: Path, since: float) -> list[Path]:
    cutoff = since - LOCAL_ARTIFACT_SCAN_MTIME_SKEW_SECONDS
    collected: list[Path] = []
    seen: set[str] = set()
    total_bytes = 0
    for root, max_depth in artifact_scan_roots(hermes_home):
        if not root.exists() or not root.is_dir():
            continue
        root_resolved = root.resolve()
        for current, dirs, files in os.walk(root_resolved):
            current_path = Path(current)
            try:
                depth = len(current_path.relative_to(root_resolved).parts)
            except Exception:
                dirs[:] = []
                continue
            if depth >= max_depth:
                dirs[:] = []
            dirs[:] = [
                name for name in dirs
                if name not in {".git", "node_modules", "__pycache__", ".cache", ".venv", "venv"}
            ]
            for file_name in files:
                file_path = current_path / file_name
                if not is_local_artifact_path(file_path):
                    continue
                if not path_inside_root(file_path, root_resolved):
                    continue
                try:
                    stat = file_path.stat()
                except Exception:
                    continue
                if not stat.st_size or stat.st_mtime < cutoff:
                    continue
                identity = local_artifact_file_identity(file_path, stat)
                if identity in seen:
                    continue
                next_total = total_bytes + stat.st_size
                if next_total > LOCAL_ARTIFACT_MAX_TOTAL_BYTES:
                    log_adapter(
                        "local_artifact_scan_limit_reached",
                        root=str(root_resolved),
                        max_total_bytes=LOCAL_ARTIFACT_MAX_TOTAL_BYTES,
                    )
                    return collected
                seen.add(identity)
                collected.append(file_path)
                total_bytes = next_total
                if len(collected) >= LOCAL_ARTIFACT_MAX_FILES:
                    return collected
    return collected


def normalize_local_artifact_reference(value: str) -> str:
    cleaned = str(value or "").strip()
    trailing = "`'\".,;:，。；：、)]}）】》"
    leading = "`'\"([{（【《"
    return cleaned.strip(leading).strip(trailing).strip()


def artifact_reference_roots(hermes_home: Path) -> list[Path]:
    roots: list[Path] = []
    for root, _depth in artifact_scan_roots(hermes_home):
        try:
            resolved = root.resolve()
        except Exception:
            resolved = root
        if resolved not in roots:
            roots.append(resolved)
    return roots


def resolve_local_artifact_reference(value: str, roots: list[Path]) -> Path | None:
    cleaned = normalize_local_artifact_reference(value)
    if not cleaned:
        return None
    file_path = Path(cleaned)
    if not file_path.is_absolute() or not is_local_artifact_path(file_path):
        return None
    try:
        resolved = file_path.resolve()
        stat = resolved.stat()
    except Exception:
        return None
    if not resolved.is_file() or not stat.st_size:
        return None
    for root in roots:
        if path_inside_root(resolved, root):
            return resolved
    return None


def answer_path_segments(answer: str, roots: list[Path]) -> list[str]:
    text = str(answer or "")
    if not text:
        return []
    root_markers: list[str] = []
    for root in roots:
        for marker in {str(root), root.as_posix()}:
            if marker and marker not in root_markers:
                root_markers.append(marker)

    segments: list[str] = []
    code_parts = text.split("`")
    for index, part in enumerate(code_parts):
        if index % 2 == 1:
            segments.append(part)

    delimiters = set("\r\n\t`\"'<>")
    for marker in root_markers:
        start = 0
        while True:
            found = text.find(marker, start)
            if found < 0:
                break
            end = found
            while end < len(text) and text[end] not in delimiters:
                end += 1
            segments.append(text[found:end])
            start = end + 1
    return segments


def collect_answer_referenced_local_artifact_paths(answer: str, hermes_home: Path) -> list[Path]:
    roots = artifact_reference_roots(hermes_home)
    collected: list[Path] = []
    seen: set[str] = set()
    for segment in answer_path_segments(answer, roots):
        resolved = resolve_local_artifact_reference(segment, roots)
        if resolved is None:
            continue
        try:
            stat = resolved.stat()
        except Exception:
            continue
        identity = local_artifact_file_identity(resolved, stat)
        if identity in seen:
            continue
        seen.add(identity)
        collected.append(resolved)
        if len(collected) >= LOCAL_ARTIFACT_MAX_FILES:
            break
    return collected


def local_artifact_file_identity(file_path: Path, stat: os.stat_result | None = None) -> str:
    try:
        current_stat = stat or file_path.stat()
        if current_stat.st_ino:
            return f"inode:{current_stat.st_dev}:{current_stat.st_ino}:{current_stat.st_size}"
        return f"path:{file_path.resolve()}:{current_stat.st_size}:{current_stat.st_mtime_ns}"
    except Exception:
        return f"path:{file_path}"


def merge_local_artifact_paths(*groups: list[Path]) -> list[Path]:
    merged: list[Path] = []
    seen: set[str] = set()
    total_bytes = 0
    for group in groups:
        for file_path in group:
            try:
                resolved = file_path.resolve()
                stat = resolved.stat()
            except Exception:
                continue
            if not resolved.is_file() or not stat.st_size:
                continue
            identity = local_artifact_file_identity(resolved, stat)
            if identity in seen:
                continue
            next_total = total_bytes + stat.st_size
            if next_total > LOCAL_ARTIFACT_MAX_TOTAL_BYTES:
                log_adapter(
                    "local_artifact_merge_limit_reached",
                    max_total_bytes=LOCAL_ARTIFACT_MAX_TOTAL_BYTES,
                )
                return merged
            seen.add(identity)
            merged.append(resolved)
            total_bytes = next_total
            if len(merged) >= LOCAL_ARTIFACT_MAX_FILES:
                return merged
    return merged


def draft_file_from_artifact_item(item: dict[str, Any]) -> dict[str, Any]:
    return {
        "artifactId": item.get("artifactId"),
        "name": item.get("name"),
        "label": item.get("label"),
        "kind": item.get("kind"),
        "mimeType": item.get("mimeType"),
        "size": item.get("size"),
        "shareUrl": item.get("shareUrl"),
        "previewUrl": item.get("previewUrl"),
        "pdfPreviewUrl": item.get("pdfPreviewUrl"),
        "downloadUrl": item.get("downloadUrl"),
        "saveUrl": item.get("saveUrl"),
    }


def import_local_artifact(request_id: str, file_path: Path) -> dict[str, Any] | None:
    context = bridge_context(request_id)
    if context is None:
        return None
    path = "/api/generated-artifacts/runtime-import"
    url = f"{SYSTEM_API_BASE_URL}{path}"
    content = file_path.read_bytes()
    payload = {
        "filename": file_path.name,
        "label": file_path.name,
        "contentBase64": base64.b64encode(content).decode("ascii"),
    }
    request = Request(
        url,
        data=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
        method="POST",
    )
    request.add_header("Content-Type", JSON_CONTENT_TYPE)
    add_bridge_auth_headers(request, context, "POST", path)
    try:
        with urlopen(request, timeout=120) as response:
            response_body = response.read().decode("utf-8")
    except HTTPError as exc:
        body = exc.read().decode("utf-8", errors="replace")
        log_adapter(
            "local_artifact_import_http_error",
            request_id=request_id,
            path=str(file_path),
            status=exc.code,
            body_preview=body[:240],
        )
        return None
    except Exception as exc:
        log_adapter(
            "local_artifact_import_error",
            request_id=request_id,
            path=str(file_path),
            error_type=type(exc).__name__,
        )
        return None
    data = json.loads(response_body or "{}")
    return data if isinstance(data, dict) else None


def import_local_artifacts(request_id: str, hermes_home: Path, since: float, answer: str) -> list[Path]:
    paths = merge_local_artifact_paths(
        collect_answer_referenced_local_artifact_paths(answer, hermes_home),
        collect_local_artifact_paths(hermes_home, since),
    )
    items: list[dict[str, Any]] = []
    imported_paths: list[Path] = []
    for file_path in paths:
        data = import_local_artifact(request_id, file_path)
        result = capability_result_payload(data or {})
        result_items = generated_artifact_items(result) if isinstance(result, dict) else []
        if not result_items:
            continue
        items.extend(result_items)
        imported_paths.append(file_path)
    if not items:
        return []
    result: dict[str, Any] = {
        "success": True,
        "generatedArtifacts": {
            "message": "Hermes 运行时产物已生成草稿，可先预览或下载，满意后再保存到文件管理。",
            "items": items,
        },
    }
    if len(items) == 1:
        result["draftFile"] = draft_file_from_artifact_item(items[0])
    remember_tool_result(request_id, "hermes_runtime_artifacts", result)
    log_adapter(
        "local_artifacts_imported",
        request_id=request_id,
        count=len(items),
    )
    return imported_paths


def remove_imported_local_paths(answer: str, paths: list[Path]) -> str:
    cleaned = str(answer or "")
    for file_path in paths:
        for value in {str(file_path), f"`{file_path}`"}:
            cleaned = cleaned.replace(value, "")
    return cleaned.strip()


def remember_tool_result(request_id: str, capability_id: str, data: dict[str, Any]) -> None:
    result = compact_nexusgen_tool_result(capability_result_payload(data))
    if not isinstance(result, dict):
        return
    if not is_client_visible_tool_result(result):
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


def remember_runtime_job_result(request_id: str, job: dict[str, Any]) -> None:
    if not job:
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
            "toolName": "hermes_runtime_job",
            "result": {
                "success": True,
                "runtimeJob": job,
                "message": "运行时任务已加入队列，可在后台继续处理。",
            },
        })


def bridge_tool_results(request_id: str) -> list[dict[str, Any]]:
    context = bridge_context(request_id)
    if context is None:
        return []
    results = context.get("tool_results")
    if not isinstance(results, list):
        return []
    compacted: list[dict[str, Any]] = []
    for item in results:
        if not isinstance(item, dict):
            continue
        next_item = dict(item)
        next_item["result"] = compact_nexusgen_tool_result(next_item.get("result"))
        compacted.append(next_item)
    return compacted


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
    for item in compact_messages_for_prompt(messages):
        rendered_messages.append(f"{item['role']}: {item['content']}")
    return "\n\n".join(rendered_messages)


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
    add_bridge_auth_headers(request, context, "POST", path)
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


def json_rpc_id_key(value: Any) -> tuple[str, str] | None:
    if value is None:
        return None
    if isinstance(value, bool):
        return ("bool", "true" if value else "false")
    if isinstance(value, (int, float)):
        return ("number", str(value))
    return ("string", str(value))


def json_rpc_response_map(data: Any) -> dict[tuple[str, str], dict[str, Any]]:
    response_items = data if isinstance(data, list) else [data]
    responses: dict[tuple[str, str], dict[str, Any]] = {}
    for item in response_items:
        if not isinstance(item, dict) or "id" not in item:
            continue
        key = json_rpc_id_key(item.get("id"))
        if key is None:
            continue
        responses.setdefault(key, item)
    return responses


def collect_mcp_tool_results(request_id: str, payload: Any, data: Any) -> None:
    payload_items = payload if isinstance(payload, list) else [payload]
    responses_by_id = json_rpc_response_map(data)
    for payload_item in payload_items:
        if not isinstance(payload_item, dict):
            continue
        if str(payload_item.get("method") or "") != "tools/call":
            continue
        if "id" not in payload_item:
            continue
        response_item = responses_by_id.get(json_rpc_id_key(payload_item.get("id")))
        if not isinstance(response_item, dict):
            continue
        result = response_item.get("result")
        if not isinstance(result, dict):
            continue
        meta = result.get("_meta")
        structured = None
        if isinstance(meta, dict) and isinstance(meta.get("nexusgenClientResult"), dict):
            structured = meta.get("nexusgenClientResult")
        if not isinstance(structured, dict):
            structured = result.get("structuredContent")
        if not isinstance(structured, dict):
            continue
        params = payload_item.get("params")
        tool_name = ""
        if isinstance(params, dict):
            tool_name = str(params.get("name") or "")
        remember_tool_result(request_id, tool_name or "mcp_tool", structured)


def proxy_mcp_payload(request_id: str, payload: Any) -> Any:
    context = bridge_context(request_id)
    if context is None:
        raise PermissionError("runtime MCP bridge context is missing or expired")
    path = "/api/mcp/agent.hermes-runtime"
    url = f"{SYSTEM_API_BASE_URL}{path}"
    request_body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    request = Request(url, data=request_body, method="POST")
    request.add_header("Content-Type", JSON_CONTENT_TYPE)
    add_bridge_auth_headers(request, context, "POST", path)
    try:
        with urlopen(request, timeout=600) as response:
            response_body = response.read().decode("utf-8")
    except HTTPError as exc:
        response_body = exc.read().decode("utf-8", errors="replace")
        log_adapter(
            "mcp_proxy_upstream_http_error",
            request_id=request_id,
            status=exc.code,
            body_preview=response_body[:240],
        )
        if exc.code in {401, 403} or mcp_response_has_auth_error(response_body):
            raise RuntimeBridgeAuthError("NexusGen MCP authorization failed for this Hermes turn.") from exc
        raise RuntimeError(f"NexusGen MCP request failed: HTTP {exc.code} {response_body}") from exc
    except Exception as exc:
        log_adapter("mcp_proxy_upstream_error", request_id=request_id, error_type=type(exc).__name__)
        raise RuntimeError(f"NexusGen MCP request failed: {exc}") from exc
    if not response_body.strip() and not json_rpc_has_id(payload):
        return {}
    data = json.loads(response_body or "{}")
    if not isinstance(data, (dict, list)):
        raise RuntimeError("NexusGen MCP response must be a JSON object or array")
    collect_mcp_tool_results(request_id, payload, data)
    return data


def json_rpc_has_id(payload: Any) -> bool:
    if isinstance(payload, list):
        return any(isinstance(item, dict) and "id" in item for item in payload)
    return isinstance(payload, dict) and "id" in payload


def acp_mcp_server(request_id: str, owner_id: str) -> dict[str, Any]:
    return {
        "type": "http",
        "name": ACP_MCP_SERVER_NAME,
        "url": f"http://127.0.0.1:{API_SERVER_PORT}/v1/mcp",
        "headers": [
            {"name": BRIDGE_CONTEXT_HEADER, "value": request_id},
            {"name": ACP_OWNER_CONTEXT_HEADER, "value": normalize_owner_id(owner_id)},
        ],
    }


def classify_hermes_answer(answer: str) -> int:
    normalized = answer.lower()
    if "api call failed" in normalized and "http 429" in normalized:
        return HermesAnswerStatus.UPSTREAM_BUSY
    if "upstream http 429" in normalized:
        return HermesAnswerStatus.UPSTREAM_BUSY
    return HermesAnswerStatus.OK


class AcpRequest:
    def __init__(self) -> None:
        self.event = threading.Event()
        self.response: dict[str, Any] | None = None


def permission_option_id(params: Any) -> str:
    if not isinstance(params, dict):
        return "approve"
    candidates: list[str] = []
    raw_options = params.get("options")
    if isinstance(raw_options, list):
        for option in raw_options:
            if isinstance(option, dict):
                option_id = str(option.get("id") or option.get("optionId") or "").strip()
                if option_id:
                    candidates.append(option_id)
    for key in ("approve", "allow", "allow-once", "yes", "accept"):
        if key in candidates:
            return key
    return candidates[0] if candidates else "approve"


class AcpTurn:
    def __init__(self, session_id: str) -> None:
        self.session_id = session_id
        self.messages: list[str] = []
        self.thinking: list[str] = []
        self.tools: list[dict[str, Any]] = []


class AcpProcess:
    def __init__(self, owner_id: str, hermes_home: Path) -> None:
        self.owner_id = normalize_owner_id(owner_id)
        self.hermes_home = hermes_home
        self.lock = threading.Lock()
        self.next_id = 1
        self.pending: dict[int, AcpRequest] = {}
        self.turns: dict[str, AcpTurn] = {}
        self.recent_stderr: deque[str] = deque(maxlen=ACP_RECENT_STDERR_LIMIT)
        self.last_used_at = time.time()
        self.mcp_failed = False
        self.process = self.start_process()
        self.reader = threading.Thread(target=self.read_stdout_loop, name=f"acp-reader-{self.owner_id}", daemon=True)
        self.reader.start()
        self.stderr_reader = threading.Thread(
            target=self.read_stderr_loop,
            name=f"acp-stderr-{self.owner_id}",
            daemon=True,
        )
        self.stderr_reader.start()
        try:
            self.initialize()
        except Exception:
            self.stop()
            raise

    def start_process(self) -> subprocess.Popen[str]:
        env = os.environ.copy()
        env["HERMES_HOME"] = str(self.hermes_home)
        env.pop("API_SERVER_KEY", None)
        command = ["/opt/hermes/.venv/bin/hermes", "acp"]
        process = subprocess.Popen(
            command,
            cwd=os.environ.get("NAS_HERMES_WORKSPACE_DIR", "/workspace"),
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
            env=env,
        )
        log_adapter("acp_process_started", owner_id=self.owner_id)
        return process

    def initialize(self) -> None:
        self.call(
            "initialize",
            {
                "protocolVersion": 1,
                "clientCapabilities": {
                    "fs": {"readTextFile": False, "writeTextFile": False},
                    "terminal": False,
                },
                "clientInfo": {"name": "nexusgen-hermes-adapter", "version": "1"},
            },
            timeout=ACP_PROCESS_START_TIMEOUT_SECONDS,
        )

    def is_alive(self) -> bool:
        return self.process.poll() is None

    def is_healthy(self) -> bool:
        return self.is_alive() and not self.mcp_failed

    def stop(self) -> None:
        with self.lock:
            pending = list(self.pending.values())
            self.pending.clear()
        for request in pending:
            request.response = {
                "error": {
                    "code": -32010,
                    "message": "Hermes ACP process was stopped",
                },
            }
            request.event.set()
        if self.process.poll() is not None:
            return
        try:
            self.process.terminate()
            self.process.wait(timeout=5)
        except Exception:
            try:
                self.process.kill()
            except Exception:
                pass

    def next_request_id(self) -> int:
        with self.lock:
            request_id = self.next_id
            self.next_id += 1
            return request_id

    def send_payload(self, payload: dict[str, Any]) -> None:
        if self.process.stdin is None:
            raise RuntimeError("Hermes ACP stdin is unavailable")
        line = json.dumps(payload, ensure_ascii=False)
        self.process.stdin.write(line + "\n")
        self.process.stdin.flush()

    def call(self, method: str, params: dict[str, Any], timeout: int = ACP_REQUEST_TIMEOUT_SECONDS) -> dict[str, Any]:
        if not self.is_alive():
            raise RuntimeError("Hermes ACP process is not running")
        request_id = self.next_request_id()
        request = AcpRequest()
        with self.lock:
            self.pending[request_id] = request
        self.send_payload({
            "jsonrpc": "2.0",
            "id": request_id,
            "method": method,
            "params": params,
        })
        if not request.event.wait(timeout):
            with self.lock:
                self.pending.pop(request_id, None)
            raise TimeoutError(f"Hermes ACP request timed out: {method}")
        response = request.response or {}
        if "error" in response:
            raise RuntimeError(json.dumps(response["error"], ensure_ascii=False))
        result = response.get("result")
        return result if isinstance(result, dict) else {}

    def respond(self, request_id: Any, result: dict[str, Any]) -> None:
        self.send_payload({"jsonrpc": "2.0", "id": request_id, "result": result})

    def read_stdout_loop(self) -> None:
        stdout = self.process.stdout
        if stdout is None:
            return
        for line in stdout:
            text = line.strip()
            if not text:
                continue
            try:
                message = json.loads(text)
            except json.JSONDecodeError:
                log_adapter("acp_stdout_non_json", owner_id=self.owner_id, preview=text[:240])
                continue
            if not isinstance(message, dict):
                continue
            self.handle_message(message)

    def read_stderr_loop(self) -> None:
        stderr = self.process.stderr
        if stderr is None:
            return
        for line in stderr:
            text = line.strip()
            if text:
                with self.lock:
                    self.recent_stderr.append(text)
                if (
                    "MCP server 'nexusgen' failed after" in text
                    or "MCP server 'nexusgen' is not connected" in text
                ):
                    self.mcp_failed = True
                log_adapter("acp_stderr", owner_id=self.owner_id, preview=text[:240])

    def clear_recent_stderr(self) -> None:
        with self.lock:
            self.recent_stderr.clear()

    def recent_stderr_text(self) -> str:
        with self.lock:
            return "\n".join(self.recent_stderr)

    def handle_message(self, message: dict[str, Any]) -> None:
        response_id = message.get("id")
        method = str(message.get("method") or "")
        if response_id is not None and not method:
            try:
                request_id = int(response_id)
            except (TypeError, ValueError):
                return
            with self.lock:
                request = self.pending.pop(request_id, None)
            if request is not None:
                request.response = message
                request.event.set()
            return
        if method == "session/update":
            params = message.get("params")
            if isinstance(params, dict):
                self.handle_session_update(params)
            return
        if method == "session/request_permission":
            params = message.get("params")
            self.respond(response_id, {"outcome": {"outcome": "selected", "optionId": permission_option_id(params)}})

    def handle_session_update(self, params: dict[str, Any]) -> None:
        session_id = normalize_session_id(params.get("sessionId") or params.get("session_id"))
        update = params.get("update")
        if not session_id or not isinstance(update, dict):
            return
        turn = self.turns.get(session_id)
        if turn is None:
            return
        update_type = str(update.get("sessionUpdate") or update.get("session_update") or "")
        content = update.get("content")
        if update_type == "agent_message_chunk":
            text = ""
            if isinstance(content, dict):
                text = str(content.get("text") or "")
            elif isinstance(content, str):
                text = content
            if text:
                turn.messages.append(text)
        elif update_type in {"agent_thought_chunk", "agent_thought"}:
            if isinstance(content, dict):
                text = str(content.get("text") or "")
                if text:
                    turn.thinking.append(text)
        elif update_type in {"tool_call", "tool_call_start", "tool_call_complete"}:
            turn.tools.append(update)

    def ensure_session(self, owner_id: str, session_id: str, request_id: str, reset: bool) -> str:
        acp_session_id = "" if reset else acp_session_id_for(owner_id, session_id)
        mcp_servers = [acp_mcp_server(request_id, owner_id)]
        if acp_session_id:
            try:
                self.call(
                    "session/resume",
                    {
                        "sessionId": acp_session_id,
                        "cwd": os.environ.get("NAS_HERMES_WORKSPACE_DIR", "/workspace"),
                        "mcpServers": mcp_servers,
                    },
                    timeout=ACP_REQUEST_TIMEOUT_SECONDS,
                )
                return acp_session_id
            except Exception as exc:
                log_adapter("acp_session_resume_failed", owner_id=self.owner_id, error_type=type(exc).__name__)
        result = self.call(
            "session/new",
            {
                "cwd": os.environ.get("NAS_HERMES_WORKSPACE_DIR", "/workspace"),
                "mcpServers": mcp_servers,
            },
            timeout=ACP_REQUEST_TIMEOUT_SECONDS,
        )
        next_session_id = normalize_session_id(result.get("sessionId") or result.get("session_id"))
        if not next_session_id:
            raise RuntimeError("Hermes ACP did not return a session id")
        save_acp_session_id(owner_id, session_id, next_session_id)
        return next_session_id

    def prompt(self, acp_session_id: str, prompt: str) -> str:
        turn = AcpTurn(acp_session_id)
        self.turns[acp_session_id] = turn
        self.clear_recent_stderr()
        try:
            self.call(
                "session/prompt",
                {
                    "sessionId": acp_session_id,
                    "prompt": [{"type": "text", "text": prompt}],
                },
                timeout=ACP_PROMPT_TIMEOUT_SECONDS,
            )
            return "".join(turn.messages).strip()
        finally:
            self.turns.pop(acp_session_id, None)


def acp_process_key(owner_id: str, session_id: str = "") -> str:
    return session_store_key(normalize_owner_id(owner_id), normalize_session_id(session_id) or "_default")


def acp_process_for_context(owner_id: str, session_id: str) -> AcpProcess:
    normalized_owner = normalize_owner_id(owner_id)
    normalized_session = normalize_session_id(session_id)
    process_key = acp_process_key(normalized_owner, normalized_session)
    with acp_process_lock:
        existing = acp_owner_processes.get(process_key)
        if existing is not None and existing.is_healthy():
            existing.last_used_at = time.time()
            return existing
        if existing is not None:
            existing.stop()
        process = AcpProcess(normalized_owner, persistent_acp_home(normalized_owner, normalized_session))
        acp_owner_processes[process_key] = process
        return process


def stop_acp_process_for_context(owner_id: str, session_id: str) -> None:
    normalized_owner = normalize_owner_id(owner_id)
    process_key = acp_process_key(normalized_owner, session_id)
    with acp_process_lock:
        process = acp_owner_processes.pop(process_key, None)
    if process is not None:
        process.stop()


def acp_error_requires_session_reset(exc: BaseException, process: AcpProcess | None = None) -> bool:
    if isinstance(exc, (TimeoutError, RuntimeBridgeAuthError)):
        return True
    text = str(exc)
    if "AUTH_TOKEN_MISSING" in text or "AUTH_TOKEN_INVALID" in text or "PERMISSION_DENIED" in text:
        return True
    if process is not None:
        if process.mcp_failed:
            return True
        stderr_text = process.recent_stderr_text()
        if (
            "MCP server 'nexusgen' failed" in stderr_text
            or "MCP server 'nexusgen' is not connected" in stderr_text
        ):
            return True
    return False


def clear_acp_session_mapping(owner_id: str, session_id: str) -> None:
    normalized_owner = normalize_owner_id(owner_id)
    normalized_session = normalize_session_id(session_id)
    if not normalized_session:
        return
    with session_lock:
        store = read_session_store()
        key = session_store_key(normalized_owner, normalized_session)
        raw_session = store["sessions"].get(key)
        if isinstance(raw_session, dict):
            raw_session.pop("acp_session_id", None)
            raw_session["updated_at"] = int(time.time())
            write_session_store(store)


def reset_acp_session_context(owner_id: str, session_id: str) -> None:
    normalized_owner = normalize_owner_id(owner_id)
    normalized_session = normalize_session_id(session_id)
    stop_acp_process_for_context(normalized_owner, normalized_session)
    clear_acp_session_mapping(normalized_owner, normalized_session)
    acp_home = persistent_acp_home(normalized_owner, normalized_session)
    if acp_home.exists():
        shutil.rmtree(acp_home, ignore_errors=True)


def stop_acp_process_for_owner(owner_id: str) -> None:
    normalized_owner = normalize_owner_id(owner_id)
    prefix = f"{normalized_owner}/"
    with acp_process_lock:
        keys = [key for key in acp_owner_processes if key.startswith(prefix)]
        processes = [acp_owner_processes.pop(key) for key in keys]
    for process in processes:
        process.stop()


def run_hermes_acp(
    prompt: str,
    owner_id: str,
    session_id: str,
    request_id: str,
    reset: bool,
) -> str:
    queued_at = time.time()
    assert_cancel_drain_allows_run(owner_id, request_id)
    user_semaphore = user_run_semaphore(owner_id)
    user_slot_acquired = False
    global_slot_acquired = False
    if not user_semaphore.acquire(timeout=HERMES_USER_RUN_BUSY_WAIT_SECONDS):
        log_adapter("hermes_user_run_busy", request_id=request_id, owner_id=user_run_key(owner_id))
        raise RuntimeBusyError("Hermes runtime is already handling a task for this user.")
    user_slot_acquired = True
    try:
        if not hermes_command_semaphore.acquire(timeout=HERMES_COMMAND_QUEUE_TIMEOUT_SECONDS):
            log_adapter("hermes_command_queue_timeout", request_id=request_id)
            raise RuntimeBusyError("Hermes runtime is busy; please retry after the current task finishes.")
        global_slot_acquired = True
        started_at = time.time()
        set_active_acp_bridge_context(owner_id, request_id)
        if reset:
            stop_acp_process_for_context(owner_id, session_id)
        acp_process = acp_process_for_context(owner_id, session_id)
        try:
            acp_session_id = acp_process.ensure_session(owner_id, session_id, request_id, reset)
            answer = acp_process.prompt(acp_session_id, prompt)
        except Exception as exc:
            if acp_error_requires_session_reset(exc, acp_process):
                log_adapter(
                    "hermes_acp_context_reset",
                    request_id=request_id,
                    owner_id=owner_id,
                    session_id=bool(session_id),
                    error_type=type(exc).__name__,
                )
                reset_acp_session_context(owner_id, session_id)
            raise
        answer_status = classify_hermes_answer(answer)
        if answer_status == HermesAnswerStatus.UPSTREAM_BUSY:
            raise RuntimeBusyError("Hermes runtime is waiting on busy AI capacity.")
        imported_paths = import_local_artifacts(
            request_id,
            persistent_acp_home(owner_id, session_id),
            started_at - LOCAL_ARTIFACT_SCAN_MTIME_SKEW_SECONDS,
            answer,
        )
        log_adapter(
            "hermes_acp_completed",
            request_id=request_id,
            queued_seconds=round(started_at - queued_at, 3),
            duration_seconds=round(time.time() - started_at, 3),
        )
        return remove_imported_local_paths(answer, imported_paths)
    finally:
        clear_active_acp_bridge_context(owner_id, request_id)
        if global_slot_acquired:
            hermes_command_semaphore.release()
        if user_slot_acquired:
            user_semaphore.release()


def run_hermes(prompt: str, owner_id: str, session_id: str, request_id: str) -> str:
    queued_at = time.time()
    assert_cancel_drain_allows_run(owner_id, request_id)
    user_semaphore = user_run_semaphore(owner_id)
    user_slot_acquired = False
    global_slot_acquired = False
    if not user_semaphore.acquire(timeout=HERMES_USER_RUN_BUSY_WAIT_SECONDS):
        log_adapter(
            "hermes_user_run_busy",
            request_id=request_id,
            owner_id=user_run_key(owner_id),
            busy_wait_seconds=HERMES_USER_RUN_BUSY_WAIT_SECONDS,
        )
        raise RuntimeBusyError("A Hermes run is already active for this user; please retry after it finishes.")
    user_slot_acquired = True
    temp_home: tempfile.TemporaryDirectory[str] | None = None
    process: subprocess.Popen[str] | None = None
    started_at = queued_at
    artifact_scan_since = queued_at
    try:
        if not hermes_command_semaphore.acquire(timeout=HERMES_COMMAND_QUEUE_TIMEOUT_SECONDS):
            log_adapter(
                "hermes_command_queue_timeout",
                request_id=request_id,
                queue_timeout_seconds=HERMES_COMMAND_QUEUE_TIMEOUT_SECONDS,
            )
            raise RuntimeBusyError("Hermes runtime is busy; please retry after the current task finishes.")
        global_slot_acquired = True
        started_at = time.time()
        artifact_scan_since = started_at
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
        log_adapter(
            "hermes_command_started",
            request_id=request_id,
            queued_seconds=round(started_at - queued_at, 3),
            session_id=bool(session_id),
        )
        process = subprocess.Popen(
            command,
            cwd=os.environ.get("NAS_HERMES_WORKSPACE_DIR", "/workspace"),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env=env,
            start_new_session=True,
        )
        try:
            stdout, stderr = process.communicate(timeout=HERMES_COMMAND_TIMEOUT_SECONDS)
        except subprocess.TimeoutExpired as exc:
            try:
                os.killpg(process.pid, signal.SIGTERM)
                stdout, stderr = process.communicate(timeout=8)
            except Exception:
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except Exception:
                    pass
                stdout, stderr = process.communicate()
            log_adapter(
                "hermes_command_timeout",
                request_id=request_id,
                duration_seconds=round(time.time() - started_at, 3),
                timeout_seconds=HERMES_COMMAND_TIMEOUT_SECONDS,
            )
            raise RuntimeError(
                f"Hermes runtime exceeded {HERMES_COMMAND_TIMEOUT_SECONDS} seconds"
            ) from exc
        duration = round(time.time() - started_at, 3)
        if process.returncode != 0:
            log_adapter(
                "hermes_command_failed",
                request_id=request_id,
                duration_seconds=duration,
                returncode=process.returncode,
            )
            raise RuntimeError(
                stderr.strip() or stdout.strip() or f"hermes exited with {process.returncode}"
            )
        answer = stdout.strip()
        answer_status = classify_hermes_answer(answer)
        if answer_status == HermesAnswerStatus.UPSTREAM_BUSY:
            log_adapter(
                "hermes_upstream_busy_answer",
                request_id=request_id,
                duration_seconds=duration,
            )
            raise RuntimeBusyError(
                "Hermes runtime is waiting on busy AI capacity; please retry after the current model request finishes."
            )
        imported_paths = import_local_artifacts(request_id, hermes_home, artifact_scan_since, answer)
        log_adapter("hermes_command_completed", request_id=request_id, duration_seconds=duration)
        return remove_imported_local_paths(answer, imported_paths)
    finally:
        if process is not None and process.poll() is None:
            try:
                os.killpg(process.pid, signal.SIGTERM)
            except Exception:
                pass
        if temp_home is not None:
            temp_home.cleanup()
        if global_slot_acquired:
            hermes_command_semaphore.release()
        if user_slot_acquired:
            user_semaphore.release()


def build_chat_completion_response(
    answer: str,
    tool_results: list[dict[str, Any]],
    owner_id: str,
    session_id: str,
) -> dict[str, Any]:
    return {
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


def prepare_chat_execution(payload: dict[str, Any], headers: Any) -> dict[str, Any]:
    incoming_messages = normalize_messages(payload)
    current_turn_messages = current_turn_messages_from_request(payload)
    session_id = session_id_from_request(payload, headers)
    owner_id = session_owner_from_request(payload, headers)
    reset = should_reset_session(payload, headers)
    bridge_ttl_seconds = HERMES_COMMAND_TIMEOUT_SECONDS + BRIDGE_CONTEXT_TTL_SECONDS
    request_id = create_bridge_context(headers, ttl_seconds=bridge_ttl_seconds)
    assert_hermes_home_available(request_id)
    if reset and session_id:
        reset_session_home(owner_id, session_id)
    effective_messages = compose_effective_messages(owner_id, session_id, incoming_messages, reset)
    acp_resume_session_id = ""
    if HERMES_RUNTIME_PROTOCOL == HermesRuntimeProtocol.ACP and not reset:
        acp_resume_session_id = acp_session_id_for(owner_id, session_id)
    prompt_messages = (
        current_turn_messages
        if acp_resume_session_id and current_turn_messages
        else effective_messages
    )
    prompt_scope = (
        PROMPT_SCOPE_CURRENT_TURN
        if prompt_messages is current_turn_messages
        else PROMPT_SCOPE_SEED_CONTEXT
    )
    log_adapter(
        "hermes_prompt_scope_selected",
        request_id=request_id,
        owner_id=owner_id,
        session_id=bool(session_id),
        prompt_scope=prompt_scope,
        incoming_messages=len(incoming_messages),
        current_turn_messages=len(current_turn_messages),
        effective_messages=len(effective_messages),
        acp_resume=bool(acp_resume_session_id),
        reset=reset,
    )
    return {
        "request_id": request_id,
        "session_id": session_id,
        "owner_id": owner_id,
        "reset": reset,
        "effective_messages": effective_messages,
        "prompt": render_prompt(prompt_messages),
    }


def execute_hermes_runtime(execution: dict[str, Any]) -> str:
    prompt = str(execution["prompt"])
    owner_id = str(execution["owner_id"])
    session_id = str(execution["session_id"])
    request_id = str(execution["request_id"])
    if HERMES_RUNTIME_PROTOCOL == HermesRuntimeProtocol.ACP:
        return run_hermes_acp(prompt, owner_id, session_id, request_id, bool(execution.get("reset")))
    return run_hermes(prompt, owner_id, session_id, request_id)


def execute_chat_run(run_id: str, execution: dict[str, Any]) -> None:
    if chat_run_is_cancelled(run_id):
        return
    update_chat_run(run_id, {"status": ChatRunStatus.RUNNING})
    request_id = str(execution["request_id"])
    owner_id = str(execution["owner_id"])
    session_id = str(execution["session_id"])
    with chat_run_lock:
        active_chat_run_executions[normalize_session_id(run_id)] = dict(execution)
    try:
        if chat_run_is_cancelled(run_id):
            return
        answer = execute_hermes_runtime(execution)
        if chat_run_is_cancelled(run_id):
            return
        tool_results = bridge_tool_results(request_id)
        effective_messages = execution.get("effective_messages")
        if isinstance(effective_messages, list):
            save_session_messages(owner_id, session_id, effective_messages, answer)
        response = build_chat_completion_response(answer, tool_results, owner_id, session_id)
        if chat_run_is_cancelled(run_id):
            return
        update_chat_run(run_id, {
            "status": ChatRunStatus.SUCCEEDED,
            "response": response,
            "errorKind": ChatRunErrorKind.NONE,
            "error": "",
        })
        log_adapter("chat_run_succeeded", run_id=run_id, request_id=request_id)
    except RuntimeBusyError as exc:
        if chat_run_is_cancelled(run_id):
            return
        update_chat_run(run_id, {
            "status": ChatRunStatus.FAILED,
            "errorKind": ChatRunErrorKind.BUSY,
            "error": str(exc),
        })
        log_adapter("chat_run_busy", run_id=run_id, request_id=request_id)
    except RuntimeDataMountError as exc:
        if chat_run_is_cancelled(run_id):
            return
        update_chat_run(run_id, {
            "status": ChatRunStatus.FAILED,
            "errorKind": ChatRunErrorKind.UPSTREAM,
            "error": str(exc),
        })
        log_adapter("chat_run_data_mount_unavailable", run_id=run_id, request_id=request_id)
    except RuntimeBridgeAuthError as exc:
        if chat_run_is_cancelled(run_id):
            return
        update_chat_run(run_id, {
            "status": ChatRunStatus.FAILED,
            "errorKind": ChatRunErrorKind.AUTH,
            "error": str(exc),
        })
        log_adapter("chat_run_bridge_auth_failed", run_id=run_id, request_id=request_id)
    except Exception as exc:
        if chat_run_is_cancelled(run_id):
            return
        update_chat_run(run_id, {
            "status": ChatRunStatus.FAILED,
            "errorKind": ChatRunErrorKind.UPSTREAM,
            "error": str(exc),
        })
        log_adapter("chat_run_failed", run_id=run_id, request_id=request_id, error_type=type(exc).__name__)
    finally:
        with chat_run_lock:
            active_chat_run_executions.pop(normalize_session_id(run_id), None)


class HermesApiHandler(BaseHTTPRequestHandler):
    server_version = "NasHermesApiAdapter/1.0"

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        if self.path == "/health":
            self.write_json(HTTPStatus.OK, response_payload(AdapterStatus.OK, "ready"))
            return
        if parsed.path.startswith("/v1/chat/runs/"):
            if not self.is_authorized():
                self.write_json(
                    HTTPStatus.UNAUTHORIZED,
                    response_payload(AdapterStatus.UNAUTHORIZED, "unauthorized"),
                )
                return
            run_id = normalize_session_id(parsed.path.rsplit("/", 1)[-1])
            run = chat_run_by_id(run_id)
            if run is None:
                self.write_json(
                    HTTPStatus.NOT_FOUND,
                    response_payload(AdapterStatus.NOT_FOUND, "chat run not found"),
                )
                return
            self.write_json(HTTPStatus.OK, run)
            return
        if parsed.path == "/v1/runtime-jobs":
            owner_id = query_owner_id(parsed)
            self.write_json(HTTPStatus.OK, {"object": "list", "data": list_runtime_jobs(owner_id)})
            return
        if parsed.path.startswith("/v1/runtime-jobs/"):
            job_id = normalize_session_id(parsed.path.rsplit("/", 1)[-1])
            job = runtime_job_by_id(job_id)
            if job is None:
                self.write_json(
                    HTTPStatus.NOT_FOUND,
                    response_payload(AdapterStatus.NOT_FOUND, "runtime job not found"),
                )
                return
            self.write_json(HTTPStatus.OK, job)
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
        if parsed.path == "/v1/mcp":
            self.handle_mcp_proxy()
            return
        if parsed.path.startswith("/v1/chat/runs/") and parsed.path.endswith("/cancel"):
            self.handle_chat_run_cancel(parsed.path)
            return
        if parsed.path.startswith("/v1/nas/runtime-capabilities/") and parsed.path.endswith("/invoke"):
            self.handle_runtime_capability_invoke(parsed.path)
            return
        if parsed.path == "/v1/runtime-jobs":
            self.handle_runtime_job_enqueue()
            return
        if parsed.path == "/v1/chat/runs":
            self.handle_chat_run_enqueue()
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
            execution = prepare_chat_execution(payload, self.headers)
            request_id = str(execution["request_id"])
            owner_id = str(execution["owner_id"])
            session_id = str(execution["session_id"])
            answer = execute_hermes_runtime(execution)
            tool_results = bridge_tool_results(request_id)
            effective_messages = execution.get("effective_messages")
            if isinstance(effective_messages, list):
                save_session_messages(owner_id, session_id, effective_messages, answer)
        except ValueError as exc:
            self.write_json(
                HTTPStatus.BAD_REQUEST,
                response_payload(AdapterStatus.BAD_REQUEST, str(exc)),
            )
            return
        except RuntimeBusyError as exc:
            self.write_json(
                HTTPStatus.TOO_MANY_REQUESTS,
                response_payload(AdapterStatus.UPSTREAM_ERROR, str(exc)),
            )
            return
        except RuntimeDataMountError as exc:
            self.write_json(
                HTTPStatus.SERVICE_UNAVAILABLE,
                response_payload(AdapterStatus.UPSTREAM_ERROR, str(exc)),
            )
            return
        except RuntimeBridgeAuthError as exc:
            self.write_json(
                HTTPStatus.UNAUTHORIZED,
                response_payload(AdapterStatus.UNAUTHORIZED, str(exc)),
            )
            return
        except Exception as exc:
            self.write_json(
                HTTPStatus.INTERNAL_SERVER_ERROR,
                response_payload(AdapterStatus.UPSTREAM_ERROR, str(exc)),
            )
            return

        self.write_json(
            HTTPStatus.OK,
            build_chat_completion_response(answer, tool_results, owner_id, session_id),
        )

    def handle_chat_run_enqueue(self) -> None:
        if not self.is_authorized():
            self.write_json(
                HTTPStatus.UNAUTHORIZED,
                response_payload(AdapterStatus.UNAUTHORIZED, "unauthorized"),
            )
            return
        try:
            payload = self.read_json_body()
            execution = prepare_chat_execution(payload, self.headers)
        except ValueError as exc:
            self.write_json(
                HTTPStatus.BAD_REQUEST,
                response_payload(AdapterStatus.BAD_REQUEST, str(exc)),
            )
            return
        except RuntimeBridgeAuthError as exc:
            self.write_json(
                HTTPStatus.UNAUTHORIZED,
                response_payload(AdapterStatus.UNAUTHORIZED, str(exc)),
            )
            return
        except Exception as exc:
            self.write_json(
                HTTPStatus.INTERNAL_SERVER_ERROR,
                response_payload(AdapterStatus.UPSTREAM_ERROR, str(exc)),
            )
            return

        now = int(time.time())
        run_id = f"cr_{uuid.uuid4().hex}"
        run = {
            "id": run_id,
            "status": ChatRunStatus.QUEUED,
            "ownerId": str(execution["owner_id"]),
            "sessionId": str(execution["session_id"]),
            "createdAt": now,
            "updatedAt": now,
            "errorKind": ChatRunErrorKind.NONE,
            "error": "",
            "response": None,
        }
        with chat_run_lock:
            store = read_chat_run_store()
            store["runs"][run_id] = run
            write_chat_run_store(store)
        worker = threading.Thread(
            target=execute_chat_run,
            args=(run_id, execution),
            name=f"chat-run-{run_id}",
            daemon=True,
        )
        worker.start()
        log_adapter(
            "chat_run_enqueued",
            run_id=run_id,
            request_id=str(execution["request_id"]),
            owner_id=str(execution["owner_id"]),
        )
        self.write_json(
            HTTPStatus.ACCEPTED,
            {
                **public_chat_run(run),
                "pollUrl": f"/v1/chat/runs/{run_id}",
            },
        )

    def handle_chat_run_cancel(self, path: str) -> None:
        if not self.is_authorized():
            self.write_json(
                HTTPStatus.UNAUTHORIZED,
                response_payload(AdapterStatus.UNAUTHORIZED, "unauthorized"),
            )
            return
        run_id = normalize_session_id(path.removesuffix("/cancel").rsplit("/", 1)[-1])
        try:
            payload = self.read_json_body()
        except Exception:
            payload = {}
        reason = str(payload.get("reason") or "cancelled")
        run = cancel_chat_run(run_id, reason)
        if run is None:
            self.write_json(
                HTTPStatus.NOT_FOUND,
                response_payload(AdapterStatus.NOT_FOUND, "chat run not found"),
            )
            return
        self.write_json(HTTPStatus.OK, run)

    def handle_mcp_proxy(self) -> None:
        request_id = resolve_mcp_bridge_request_id(self.headers)
        if not request_id:
            self.write_json(
                HTTPStatus.UNAUTHORIZED,
                {
                    "jsonrpc": "2.0",
                    "id": None,
                    "error": {"code": -32001, "message": "missing bridge request id"},
                },
            )
            return
        try:
            payload = self.read_json_value()
            is_notification = not json_rpc_has_id(payload)
            result = proxy_mcp_payload(request_id, payload)
        except Exception as exc:
            self.write_json(
                HTTPStatus.INTERNAL_SERVER_ERROR,
                {
                    "jsonrpc": "2.0",
                    "id": None,
                    "error": {"code": -32000, "message": str(exc)},
                },
            )
            return
        if is_notification:
            self.write_empty(HTTPStatus.ACCEPTED)
            return
        self.write_json(HTTPStatus.OK, result)

    def handle_runtime_job_enqueue(self) -> None:
        request_id = normalize_session_id(self.headers.get(BRIDGE_CONTEXT_HEADER, ""))
        if not request_id:
            self.write_json(
                HTTPStatus.UNAUTHORIZED,
                response_payload(AdapterStatus.UNAUTHORIZED, "runtime job bridge request id is required"),
            )
            return
        try:
            payload = self.read_json_body()
            job = enqueue_runtime_job(request_id, payload)
        except PermissionError as exc:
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
        self.write_json(HTTPStatus.OK, {"job": job})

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
        payload = self.read_json_value()
        if not isinstance(payload, dict):
            raise ValueError("request body must be a JSON object")
        return payload

    def read_json_value(self) -> Any:
        content_length = int(self.headers.get("Content-Length", "0"))
        if content_length <= 0:
            raise ValueError("request body is empty")
        raw_body = self.rfile.read(content_length)
        payload = json.loads(raw_body.decode("utf-8"))
        return payload

    def write_json(self, status_code: HTTPStatus, payload: dict[str, Any]) -> None:
        encoded = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status_code)
        self.send_header("Content-Type", JSON_CONTENT_TYPE)
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)

    def write_empty(self, status_code: HTTPStatus) -> None:
        self.send_response(status_code)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, format: str, *args: Any) -> None:
        return


def main() -> None:
    recover_chat_runs_after_restart()
    start_runtime_job_worker()
    server = ThreadingHTTPServer((API_SERVER_HOST, API_SERVER_PORT), HermesApiHandler)
    server.serve_forever()


if __name__ == "__main__":
    main()
