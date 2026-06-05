from __future__ import annotations

import json
import os
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

from agent.image_gen_provider import (
    DEFAULT_ASPECT_RATIO,
    ImageGenProvider,
    error_response,
    resolve_aspect_ratio,
    success_response,
)


BRIDGE_CONTEXT_HEADER = "X-Nas-Bridge-Request-Id"
BRIDGE_ENDPOINT = "http://127.0.0.1:8642/v1/nas/runtime-capabilities/{capability_id}/invoke"
PROVIDER_NAME = "nexusgen"
MODEL_NAME = "nexusgen-image-generate"


def _bridge_request_id() -> str:
    return str(os.environ.get("NAS_BRIDGE_REQUEST_ID", "") or "").strip()


def _invoke_capability(capability_id: str, arguments: dict[str, Any]) -> dict[str, Any]:
    request_id = _bridge_request_id()
    if not request_id:
        return {
            "success": False,
            "message": "NexusGen capability bridge is not available for this Hermes turn.",
        }

    body = json.dumps({"arguments": arguments}, ensure_ascii=False).encode("utf-8")
    request = Request(
        BRIDGE_ENDPOINT.format(capability_id=capability_id),
        data=body,
        method="POST",
    )
    request.add_header("Content-Type", "application/json; charset=utf-8")
    request.add_header(BRIDGE_CONTEXT_HEADER, request_id)
    try:
        with urlopen(request, timeout=180) as response:
            raw = response.read().decode("utf-8")
    except HTTPError as exc:
        raw = exc.read().decode("utf-8")
        return {"success": False, "status": exc.code, "message": raw or str(exc)}
    except URLError as exc:
        return {
            "success": False,
            "message": f"NexusGen capability bridge request failed: {exc.reason}",
        }
    except Exception as exc:
        return {
            "success": False,
            "message": f"NexusGen capability bridge request failed: {exc}",
        }

    try:
        data = json.loads(raw or "{}")
    except json.JSONDecodeError:
        return {"success": False, "message": raw}
    return data if isinstance(data, dict) else {"success": False, "message": str(data)}


def _capability_result(data: dict[str, Any]) -> dict[str, Any]:
    result = data.get("result")
    if isinstance(result, dict):
        return result
    return data


def _first_image_url(result: dict[str, Any]) -> str:
    image_url = str(result.get("imageUrl") or result.get("url") or "").strip()
    if image_url:
        return image_url
    urls = result.get("imageUrls")
    if isinstance(urls, list):
        for item in urls:
            candidate = str(item or "").strip()
            if candidate:
                return candidate
    draft_file = result.get("draftFile")
    if isinstance(draft_file, dict):
        return str(draft_file.get("previewUrl") or "").strip()
    return ""


def _result_error(result: dict[str, Any]) -> str:
    for key in ("message", "error"):
        value = result.get(key)
        if isinstance(value, str) and value.strip():
            return value.strip()
    error = result.get("error")
    if isinstance(error, dict):
        for key in ("message", "code"):
            value = error.get(key)
            if isinstance(value, str) and value.strip():
                return value.strip()
    return "NexusGen image generation capability returned no image."


class NexusGenImageGenProvider(ImageGenProvider):
    @property
    def name(self) -> str:
        return PROVIDER_NAME

    @property
    def display_name(self) -> str:
        return "NexusGen"

    def list_models(self) -> list[dict[str, Any]]:
        return [
            {
                "id": MODEL_NAME,
                "display": "NexusGen local image capability",
                "speed": "provider dependent",
                "strengths": "Uses the currently installed NexusGen image.generate provider.",
                "price": "local",
            }
        ]

    def default_model(self) -> str:
        return MODEL_NAME

    def get_setup_schema(self) -> dict[str, Any]:
        return {
            "name": "NexusGen",
            "badge": "local",
            "tag": "Routes image generation through NexusGen runtime capabilities.",
            "env_vars": [],
        }

    def generate(
        self,
        prompt: str,
        aspect_ratio: str = DEFAULT_ASPECT_RATIO,
        **kwargs: Any,
    ) -> dict[str, Any]:
        normalized_prompt = str(prompt or "").strip()
        normalized_aspect_ratio = resolve_aspect_ratio(aspect_ratio)
        if not normalized_prompt:
            return error_response(
                error="Prompt is required",
                error_type="invalid_input",
                provider=self.name,
                model=MODEL_NAME,
                prompt="",
                aspect_ratio=normalized_aspect_ratio,
            )

        arguments = dict(kwargs)
        arguments["prompt"] = normalized_prompt
        arguments["aspect_ratio"] = normalized_aspect_ratio
        result = _capability_result(_invoke_capability("image.generate", arguments))
        image = _first_image_url(result)
        if not image:
            return error_response(
                error=_result_error(result),
                error_type="nexusgen_capability_error",
                provider=self.name,
                model=MODEL_NAME,
                prompt=normalized_prompt,
                aspect_ratio=normalized_aspect_ratio,
            )
        return success_response(
            image=image,
            model=MODEL_NAME,
            prompt=normalized_prompt,
            aspect_ratio=normalized_aspect_ratio,
            provider=self.name,
            extra={"nexusgen": result},
        )


def register(ctx) -> None:
    ctx.register_image_gen_provider(NexusGenImageGenProvider())
