from __future__ import annotations

import json
import os
import queue
import shutil
import sqlite3
import subprocess
import threading
import time
import traceback
import urllib.parse
import urllib.request
import uuid
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any


RUNTIME_READY = 1
CAPABILITY_AVAILABLE = 1
CAPABILITY_NOT_CONFIGURED = 2
REASON_NONE = 0
REASON_DEPENDENCY_MISSING = 5

TASK_QUEUED = 1
TASK_RUNNING = 2
TASK_SUCCEEDED = 3
TASK_FAILED = 4
TASK_CANCELLED = 5

ERROR_BAD_REQUEST = 1001
ERROR_RUNTIME = 1002
ERROR_TASK_NOT_FOUND = 1003

FORMAT_SRT = "srt"
FORMAT_VTT = "vtt"
FORMAT_JSON = "json"
FORMAT_INDEX_MANIFEST = "index_manifest"
SUPPORTED_FORMATS = {FORMAT_SRT, FORMAT_VTT, FORMAT_JSON}


@dataclass(frozen=True)
class RuntimeConfig:
    service_name: str
    listen_addr: str
    listen_port: int
    workspace_root: Path
    state_dir: Path
    model_dir: Path
    ffmpeg_bin: Path
    default_model: str
    accurate_model: str
    device: str
    compute_type: str
    max_concurrent_tasks: int
    segment_max_chars: int
    segment_max_duration_sec: float
    segment_pause_sec: float


def load_config() -> RuntimeConfig:
    config_path = Path(os.environ.get("WHISPERX_SUBTITLE_CONFIG", "/config/runtime.json"))
    payload: dict[str, Any] = {}
    if config_path.exists():
        payload = json.loads(config_path.read_text(encoding="utf-8"))
    workspace_root = Path(os.environ.get("WHISPERX_WORKSPACE", payload.get("workspace_root") or "/workspace"))
    state_dir = Path(os.environ.get("WHISPERX_STATE_DIR", payload.get("state_dir") or "/state"))
    model_dir = Path(os.environ.get("WHISPERX_MODEL_DIR", payload.get("model_dir") or "/models"))
    ffmpeg_bin = Path(os.environ.get("WHISPERX_FFMPEG_BIN", payload.get("ffmpeg_bin") or "/usr/lib/jellyfin-ffmpeg/ffmpeg"))
    return RuntimeConfig(
        service_name=str(payload.get("service_name") or "whisperx-subtitle-runtime"),
        listen_addr=str(payload.get("listen_addr") or "0.0.0.0"),
        listen_port=int(payload.get("listen_port") or 8080),
        workspace_root=workspace_root,
        state_dir=state_dir,
        model_dir=model_dir,
        ffmpeg_bin=ffmpeg_bin,
        default_model=str(payload.get("default_model") or "large-v3-turbo"),
        accurate_model=str(payload.get("accurate_model") or "large-v3"),
        device=str(payload.get("device") or "auto"),
        compute_type=str(payload.get("compute_type") or "auto"),
        max_concurrent_tasks=max(1, int(payload.get("max_concurrent_tasks") or 1)),
        segment_max_chars=max(12, int(payload.get("segment_max_chars") or 42)),
        segment_max_duration_sec=max(2.0, float(payload.get("segment_max_duration_sec") or 7.0)),
        segment_pause_sec=max(0.2, float(payload.get("segment_pause_sec") or 0.8)),
    )


class TaskStore:
    def __init__(self, db_path: Path) -> None:
        self.db_path = db_path
        self.lock = threading.Lock()
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        with self.connect() as db:
            db.execute(
                """
                CREATE TABLE IF NOT EXISTS subtitle_tasks (
                  id TEXT PRIMARY KEY,
                  status INTEGER NOT NULL,
                  request_json TEXT NOT NULL,
                  result_json TEXT NOT NULL DEFAULT '{}',
                  error_code INTEGER NOT NULL DEFAULT 0,
                  error_message TEXT NOT NULL DEFAULT '',
                  created_at INTEGER NOT NULL,
                  updated_at INTEGER NOT NULL
                )
                """
            )

    def connect(self) -> sqlite3.Connection:
        db = sqlite3.connect(self.db_path)
        db.row_factory = sqlite3.Row
        return db

    def insert(self, task_id: str, request: dict[str, Any]) -> None:
        now = int(time.time())
        with self.lock, self.connect() as db:
            db.execute(
                """
                INSERT INTO subtitle_tasks (id, status, request_json, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?)
                """,
                (task_id, TASK_QUEUED, json.dumps(request, ensure_ascii=False), now, now),
            )

    def update(
        self,
        task_id: str,
        status: int,
        result: dict[str, Any] | None = None,
        error_code: int = 0,
        error_message: str = "",
    ) -> None:
        now = int(time.time())
        with self.lock, self.connect() as db:
            db.execute(
                """
                UPDATE subtitle_tasks
                SET status = ?, result_json = ?, error_code = ?, error_message = ?, updated_at = ?
                WHERE id = ?
                """,
                (
                    status,
                    json.dumps(result or {}, ensure_ascii=False),
                    int(error_code),
                    str(error_message or ""),
                    now,
                    task_id,
                ),
            )

    def get(self, task_id: str) -> dict[str, Any] | None:
        with self.connect() as db:
            row = db.execute("SELECT * FROM subtitle_tasks WHERE id = ?", (task_id,)).fetchone()
        if row is None:
            return None
        item = dict(row)
        item["request"] = json.loads(item.pop("request_json") or "{}")
        item["result"] = json.loads(item.pop("result_json") or "{}")
        return item

    def list_recent(self, limit: int = 30) -> list[dict[str, Any]]:
        with self.connect() as db:
            rows = db.execute(
                "SELECT * FROM subtitle_tasks ORDER BY created_at DESC LIMIT ?",
                (max(1, min(limit, 100)),),
            ).fetchall()
        out = []
        for row in rows:
            item = dict(row)
            item["request"] = json.loads(item.pop("request_json") or "{}")
            item["result"] = json.loads(item.pop("result_json") or "{}")
            out.append(item)
        return out


class SubtitleRuntime:
    def __init__(self, cfg: RuntimeConfig) -> None:
        self.cfg = cfg
        self.cfg.workspace_root.mkdir(parents=True, exist_ok=True)
        self.cfg.state_dir.mkdir(parents=True, exist_ok=True)
        self.cfg.model_dir.mkdir(parents=True, exist_ok=True)
        self.store = TaskStore(self.cfg.state_dir / "subtitle_tasks.sqlite")
        self.jobs: queue.Queue[str] = queue.Queue()
        self.dependencies = dependency_status(self.cfg)
        self.workers = []
        for _ in range(self.cfg.max_concurrent_tasks):
            worker = threading.Thread(target=self.worker_loop, daemon=True)
            worker.start()
            self.workers.append(worker)

    def submit(self, request: dict[str, Any]) -> dict[str, Any]:
        source = request.get("source")
        if not isinstance(source, dict) or not str(source.get("url") or "").strip():
            raise ValueError("source.url is required")
        formats = normalize_formats(request.get("formats"))
        request["formats"] = formats
        request["align"] = bool(request.get("align", True))
        request["mode"] = normalize_mode(request.get("mode"))
        task_id = uuid.uuid4().hex
        self.store.insert(task_id, request)
        self.jobs.put(task_id)
        return self.store.get(task_id) or {"id": task_id, "status": TASK_QUEUED}

    def worker_loop(self) -> None:
        while True:
            task_id = self.jobs.get()
            try:
                task = self.store.get(task_id)
                if task is None:
                    continue
                self.store.update(task_id, TASK_RUNNING)
                result = run_subtitle_pipeline(self.cfg, task_id, task["request"])
                self.store.update(task_id, TASK_SUCCEEDED, result=result)
            except Exception as exc:
                self.store.update(
                    task_id,
                    TASK_FAILED,
                    error_code=ERROR_RUNTIME,
                    error_message=str(exc),
                    result={"trace": traceback.format_exc(limit=8)},
                )
            finally:
                self.jobs.task_done()


def dependency_status(cfg: RuntimeConfig) -> dict[str, Any]:
    missing = []
    if not cfg.ffmpeg_bin.exists() or not os.access(cfg.ffmpeg_bin, os.X_OK):
        missing.append(str(cfg.ffmpeg_bin))
    for module_name in ("faster_whisper", "whisperx"):
        try:
            __import__(module_name)
        except Exception:
            missing.append(module_name)
    return {
        "missing": missing,
        "ready": len(missing) == 0,
    }


def normalize_formats(raw: Any) -> list[str]:
    if not isinstance(raw, list) or not raw:
        return [FORMAT_SRT, FORMAT_VTT, FORMAT_JSON]
    out = []
    for item in raw:
        value = str(item or "").strip().lower()
        if value in SUPPORTED_FORMATS and value not in out:
            out.append(value)
    if not out:
        raise ValueError("formats must contain srt, vtt, or json")
    return out


def normalize_mode(raw: Any) -> str:
    value = str(raw or "").strip().lower()
    if value in {"fast", "accurate"}:
        return value
    return "fast"


def safe_filename(value: str) -> str:
    name = Path(value).name.strip()
    keep = []
    for char in name:
        if char.isalnum() or char in {".", "-", "_", " "}:
            keep.append(char)
    out = "".join(keep).strip(" .")
    return out or "source-video"


def download_source(source: dict[str, Any], target: Path) -> None:
    url = str(source.get("url") or "").strip()
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in {"http", "https"}:
        raise ValueError("source.url must be http or https")
    request = urllib.request.Request(url, headers={"User-Agent": "NexusGen-WhisperX-Subtitle/1.0"})
    with urllib.request.urlopen(request, timeout=30) as response, target.open("wb") as handle:
        shutil.copyfileobj(response, handle, length=1024 * 1024)


def extract_audio(ffmpeg_bin: Path, video_path: Path, audio_path: Path) -> None:
    command = [
        str(ffmpeg_bin),
        "-hide_banner",
        "-y",
        "-i",
        str(video_path),
        "-vn",
        "-ac",
        "1",
        "-ar",
        "16000",
        "-f",
        "wav",
        str(audio_path),
    ]
    subprocess.run(command, check=True)


def run_subtitle_pipeline(cfg: RuntimeConfig, task_id: str, request: dict[str, Any]) -> dict[str, Any]:
    from faster_whisper import WhisperModel

    work_dir = cfg.workspace_root / "tasks" / task_id
    input_dir = work_dir / "input"
    output_dir = work_dir / "outputs"
    input_dir.mkdir(parents=True, exist_ok=True)
    output_dir.mkdir(parents=True, exist_ok=True)

    source = request["source"]
    filename = safe_filename(str(source.get("filename") or urllib.parse.urlparse(source["url"]).path or "source-video"))
    video_path = input_dir / filename
    audio_path = work_dir / "audio.wav"

    download_source(source, video_path)
    extract_audio(cfg.ffmpeg_bin, video_path, audio_path)

    model_name = cfg.accurate_model if request.get("mode") == "accurate" else cfg.default_model
    model = WhisperModel(
        model_name,
        device=cfg.device,
        compute_type=cfg.compute_type,
        download_root=str(cfg.model_dir),
    )
    transcribe_kwargs: dict[str, Any] = {
        "vad_filter": True,
        "word_timestamps": True,
    }
    language = str(request.get("language") or "").strip()
    if language:
        transcribe_kwargs["language"] = language
    segments_iter, info = model.transcribe(str(audio_path), **transcribe_kwargs)
    segments = [
        {
            "start": float(segment.start),
            "end": float(segment.end),
            "text": segment.text.strip(),
            "words": [
                {
                    "start": float(word.start),
                    "end": float(word.end),
                    "word": str(word.word),
                    "probability": float(word.probability),
                }
                for word in (segment.words or [])
                if word.start is not None and word.end is not None
            ],
        }
        for segment in segments_iter
    ]
    detected_language = language or str(getattr(info, "language", "") or "")
    if request.get("align", True):
        segments = align_segments(str(audio_path), segments, detected_language, cfg)
    cues = resegment_segments(segments, cfg)

    artifacts: dict[str, str] = {}
    if FORMAT_JSON in request["formats"]:
        json_path = output_dir / "subtitles.json"
        json_path.write_text(json.dumps({"language": detected_language, "segments": segments, "cues": cues}, ensure_ascii=False, indent=2), encoding="utf-8")
        artifacts[FORMAT_JSON] = str(json_path)
    if FORMAT_SRT in request["formats"]:
        srt_path = output_dir / "subtitles.srt"
        srt_path.write_text(format_srt(cues), encoding="utf-8")
        artifacts[FORMAT_SRT] = str(srt_path)
    if FORMAT_VTT in request["formats"]:
        vtt_path = output_dir / "subtitles.vtt"
        vtt_path.write_text(format_vtt(cues), encoding="utf-8")
        artifacts[FORMAT_VTT] = str(vtt_path)
    index_manifest_path = output_dir / "index_manifest.json"
    index_manifest_path.write_text(
        json.dumps(
            build_index_manifest(
                task_id=task_id,
                request=request,
                language=detected_language,
                model_name=model_name,
                cues=cues,
                artifacts=artifacts,
            ),
            ensure_ascii=False,
            indent=2,
        ),
        encoding="utf-8",
    )
    artifacts[FORMAT_INDEX_MANIFEST] = str(index_manifest_path)
    return {
        "task_id": task_id,
        "language": detected_language,
        "model": model_name,
        "artifacts": artifacts,
        "cue_count": len(cues),
        "source_size": video_path.stat().st_size,
    }


def build_index_manifest(
    task_id: str,
    request: dict[str, Any],
    language: str,
    model_name: str,
    cues: list[dict[str, Any]],
    artifacts: dict[str, str],
) -> dict[str, Any]:
    source = request.get("source") if isinstance(request.get("source"), dict) else {}
    return {
        "schemaVersion": 1,
        "artifactKind": 1,
        "taskId": task_id,
        "source": {
            "filename": str(source.get("filename") or ""),
            "url": str(source.get("url") or ""),
        },
        "language": language,
        "model": model_name,
        "formats": sorted(artifacts.keys()),
        "artifacts": artifacts,
        "cueCount": len(cues),
        "segments": cues,
    }


def align_segments(audio_path: str, segments: list[dict[str, Any]], language: str, cfg: RuntimeConfig) -> list[dict[str, Any]]:
    import whisperx

    if not language:
        return segments
    device = alignment_device(cfg.device)
    align_model, metadata = whisperx.load_align_model(language_code=language, device=device, model_dir=str(cfg.model_dir))
    aligned = whisperx.align(segments, align_model, metadata, audio_path, device, return_char_alignments=False)
    out = aligned.get("segments")
    return out if isinstance(out, list) else segments


def alignment_device(raw: str) -> str:
    value = str(raw or "").strip().lower()
    if value and value != "auto":
        return value
    try:
        import torch

        return "cuda" if torch.cuda.is_available() else "cpu"
    except Exception:
        return "cpu"


def resegment_segments(segments: list[dict[str, Any]], cfg: RuntimeConfig) -> list[dict[str, Any]]:
    cues: list[dict[str, Any]] = []
    current_words: list[dict[str, Any]] = []

    def flush() -> None:
        if not current_words:
            return
        text = "".join(str(word.get("word") or "") for word in current_words).strip()
        if text:
            cues.append({
                "start": float(current_words[0]["start"]),
                "end": float(current_words[-1]["end"]),
                "text": text,
            })
        current_words.clear()

    for segment in segments:
        words = segment.get("words") or []
        if not words:
            text = str(segment.get("text") or "").strip()
            if text:
                cues.append({
                    "start": float(segment.get("start") or 0.0),
                    "end": float(segment.get("end") or 0.0),
                    "text": text,
                })
            continue
        for word in words:
            start = float(word.get("start") or 0.0)
            end = float(word.get("end") or start)
            text = str(word.get("word") or "")
            if current_words and start - float(current_words[-1]["end"]) >= cfg.segment_pause_sec:
                flush()
            current_words.append({"start": start, "end": end, "word": text})
            joined = "".join(str(item.get("word") or "") for item in current_words)
            duration = float(current_words[-1]["end"]) - float(current_words[0]["start"])
            if len(joined) >= cfg.segment_max_chars or duration >= cfg.segment_max_duration_sec or text.rstrip().endswith(tuple("。！？!?；;")):
                flush()
    flush()
    return cues


def timestamp_srt(value: float) -> str:
    millis = int(round(max(0.0, value) * 1000))
    hours, rem = divmod(millis, 3_600_000)
    minutes, rem = divmod(rem, 60_000)
    seconds, ms = divmod(rem, 1000)
    return f"{hours:02d}:{minutes:02d}:{seconds:02d},{ms:03d}"


def timestamp_vtt(value: float) -> str:
    return timestamp_srt(value).replace(",", ".")


def format_srt(cues: list[dict[str, Any]]) -> str:
    blocks = []
    for index, cue in enumerate(cues, start=1):
        blocks.append(f"{index}\n{timestamp_srt(cue['start'])} --> {timestamp_srt(cue['end'])}\n{cue['text']}\n")
    return "\n".join(blocks)


def format_vtt(cues: list[dict[str, Any]]) -> str:
    blocks = ["WEBVTT\n"]
    for cue in cues:
        blocks.append(f"{timestamp_vtt(cue['start'])} --> {timestamp_vtt(cue['end'])}\n{cue['text']}\n")
    return "\n".join(blocks)


def json_response(handler: BaseHTTPRequestHandler, status: int, payload: dict[str, Any]) -> None:
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    handler.send_response(status)
    handler.send_header("Content-Type", "application/json; charset=utf-8")
    handler.send_header("Content-Length", str(len(body)))
    handler.end_headers()
    handler.wfile.write(body)


def error_response(handler: BaseHTTPRequestHandler, status: int, code: int, message: str) -> None:
    json_response(handler, status, {"error": {"code": code, "message": message}})


def read_json(handler: BaseHTTPRequestHandler) -> dict[str, Any]:
    length = int(handler.headers.get("Content-Length") or "0")
    if length <= 0:
        return {}
    raw = handler.rfile.read(length)
    payload = json.loads(raw.decode("utf-8"))
    if isinstance(payload, dict) and isinstance(payload.get("arguments"), dict):
        return payload["arguments"]
    return payload if isinstance(payload, dict) else {}


class RuntimeHandler(BaseHTTPRequestHandler):
    runtime: SubtitleRuntime

    def log_message(self, fmt: str, *args: Any) -> None:
        print("[whisperx-subtitle]", fmt % args, flush=True)

    def do_GET(self) -> None:
        if self.path == "/health":
            missing = self.runtime.dependencies["missing"]
            json_response(self, 200, {
                "service": self.runtime.cfg.service_name,
                "runtimeStatus": RUNTIME_READY,
                "capabilityStatus": CAPABILITY_AVAILABLE if not missing else CAPABILITY_NOT_CONFIGURED,
                "reasonCode": REASON_NONE if not missing else REASON_DEPENDENCY_MISSING,
                "missingDependencies": missing,
            })
            return
        if self.path.startswith("/v1/subtitles/tasks/"):
            task_id = self.path.rsplit("/", 1)[-1].strip()
            task = self.runtime.store.get(task_id)
            if task is None:
                error_response(self, 404, ERROR_TASK_NOT_FOUND, "task not found")
                return
            json_response(self, 200, {"task": task})
            return
        error_response(self, 404, ERROR_BAD_REQUEST, "not found")

    def do_POST(self) -> None:
        try:
            if self.path == "/v1/subtitles/extract":
                request = read_json(self)
                task = self.runtime.submit(request)
                json_response(self, 202, {"task": task})
                return
            if self.path == "/v1/subtitles/tasks":
                request = read_json(self)
                task_id = str(request.get("task_id") or "").strip()
                task = self.runtime.store.get(task_id)
                if task is None:
                    error_response(self, 404, ERROR_TASK_NOT_FOUND, "task not found")
                    return
                json_response(self, 200, {"task": task})
                return
            error_response(self, 404, ERROR_BAD_REQUEST, "not found")
        except ValueError as exc:
            error_response(self, 400, ERROR_BAD_REQUEST, str(exc))
        except Exception as exc:
            error_response(self, 500, ERROR_RUNTIME, str(exc))


def main() -> None:
    cfg = load_config()
    runtime = SubtitleRuntime(cfg)
    RuntimeHandler.runtime = runtime
    server = ThreadingHTTPServer((cfg.listen_addr, cfg.listen_port), RuntimeHandler)
    print(f"[whisperx-subtitle] listening on {cfg.listen_addr}:{cfg.listen_port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
