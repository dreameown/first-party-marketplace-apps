#!/usr/bin/env python3
from __future__ import annotations

import json
import os
import subprocess
import time
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any


DEFAULT_MODEL_NAME = "hermes-agent"
JSON_CONTENT_TYPE = "application/json; charset=utf-8"


class AdapterStatus:
    OK = 0
    BAD_REQUEST = 1
    UNAUTHORIZED = 2
    NOT_FOUND = 3
    UPSTREAM_ERROR = 4


def env_int(name: str, default: int) -> int:
    raw_value = os.environ.get(name)
    if raw_value is None:
        return default
    try:
        return int(raw_value)
    except ValueError:
        return default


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


def extract_prompt(payload: dict[str, Any]) -> str:
    messages = payload.get("messages")
    if not isinstance(messages, list) or not messages:
        raise ValueError("messages must be a non-empty array")

    rendered_messages: list[str] = []
    for item in messages:
        if not isinstance(item, dict):
            continue
        role = item.get("role", "user")
        content = item.get("content", "")
        if isinstance(content, list):
            content = "\n".join(
                part.get("text", "") for part in content if isinstance(part, dict)
            )
        if not isinstance(content, str):
            content = str(content)
        rendered_messages.append(f"{role}: {content}")

    if not rendered_messages:
        raise ValueError("messages did not contain text content")
    return "\n\n".join(rendered_messages)


def run_hermes(prompt: str) -> str:
    command = [
        "/opt/hermes/.venv/bin/hermes",
        "-z",
        prompt,
        "--accept-hooks",
    ]
    completed = subprocess.run(
        command,
        cwd=os.environ.get("NAS_HERMES_WORKSPACE_DIR", "/workspace"),
        check=False,
        capture_output=True,
        text=True,
        timeout=env_int("HERMES_API_ADAPTER_TIMEOUT_SECONDS", 1800),
    )
    if completed.returncode != 0:
        stderr = completed.stderr.strip()
        stdout = completed.stdout.strip()
        raise RuntimeError(stderr or stdout or f"hermes exited with {completed.returncode}")
    return completed.stdout.strip()


class HermesApiHandler(BaseHTTPRequestHandler):
    server_version = "NasHermesApiAdapter/1.0"

    def do_GET(self) -> None:
        if self.path == "/health":
            self.write_json(HTTPStatus.OK, response_payload(AdapterStatus.OK, "ready"))
            return
        if self.path == "/v1/models":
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
        self.write_json(
            HTTPStatus.NOT_FOUND,
            response_payload(AdapterStatus.NOT_FOUND, "endpoint not found"),
        )

    def do_POST(self) -> None:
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
            prompt = extract_prompt(payload)
            answer = run_hermes(prompt)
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
        }
        self.write_json(HTTPStatus.OK, response)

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
    host = os.environ.get("API_SERVER_HOST", "0.0.0.0")
    port = env_int("API_SERVER_PORT", 8642)
    server = ThreadingHTTPServer((host, port), HermesApiHandler)
    server.serve_forever()


if __name__ == "__main__":
    main()
