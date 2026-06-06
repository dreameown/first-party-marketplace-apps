"""NexusGen runtime capability bridge for Hermes Agent."""
from __future__ import annotations

import json
import os
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


BRIDGE_ENDPOINT = "http://127.0.0.1:8642/v1/nas/runtime-capabilities/{capability_id}/invoke"
RUNTIME_JOB_ENDPOINT = "http://127.0.0.1:8642/v1/runtime-jobs"
BRIDGE_CONTEXT_HEADER = "X-Nas-Bridge-Request-Id"
RUNTIME_JOB_KIND_HERMES_GIT_SKILL_INSTALL = 1


def _bridge_request_id() -> str:
    return str(os.environ.get("NAS_BRIDGE_REQUEST_ID", "") or "").strip()


def _invoke_capability(capability_id: str, arguments: dict) -> dict:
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
        with urlopen(request, timeout=600) as response:
            raw = response.read().decode("utf-8")
    except HTTPError as exc:
        raw = exc.read().decode("utf-8")
        return {
            "success": False,
            "status": exc.code,
            "message": raw or str(exc),
        }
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
        return {
            "success": False,
            "message": raw,
        }
    return data if isinstance(data, dict) else {"success": False, "message": str(data)}


def _capability_result(data: dict) -> dict:
    result = data.get("result")
    if isinstance(result, dict):
        return result
    return data


def _request_json(url: str, body: dict | None = None, timeout: int = 600) -> dict:
    request_id = _bridge_request_id()
    if not request_id:
        return {
            "success": False,
            "message": "NexusGen runtime bridge is not available for this Hermes turn.",
        }
    data = None
    method = "GET"
    if body is not None:
        data = json.dumps(body, ensure_ascii=False).encode("utf-8")
        method = "POST"
    request = Request(url, data=data, method=method)
    request.add_header("Content-Type", "application/json; charset=utf-8")
    request.add_header(BRIDGE_CONTEXT_HEADER, request_id)
    try:
        with urlopen(request, timeout=timeout) as response:
            raw = response.read().decode("utf-8")
    except HTTPError as exc:
        raw = exc.read().decode("utf-8")
        return {
            "success": False,
            "status": exc.code,
            "message": raw or str(exc),
        }
    except URLError as exc:
        return {
            "success": False,
            "message": f"NexusGen runtime bridge request failed: {exc.reason}",
        }
    except Exception as exc:
        return {
            "success": False,
            "message": f"NexusGen runtime bridge request failed: {exc}",
        }
    try:
        parsed = json.loads(raw or "{}")
    except json.JSONDecodeError:
        return {
            "success": False,
            "message": raw,
        }
    return parsed if isinstance(parsed, dict) else {"success": False, "message": str(parsed)}


def _image_result_markdown(result: dict) -> str:
    urls = result.get("imageUrls")
    if not isinstance(urls, list):
        urls = []
    markdown = []
    for index, url in enumerate(urls, start=1):
        if isinstance(url, str) and url.strip():
            markdown.append(f"![generated image {index}]({url.strip()})")
    draft_file = result.get("draftFile")
    if isinstance(draft_file, dict):
        preview_url = str(draft_file.get("previewUrl") or "").strip()
        if preview_url and not markdown:
            markdown.append(f"![generated image]({preview_url})")
    return "\n".join(markdown)


def _generate_image(params, **kwargs):
    del kwargs
    prompt = str(params.get("prompt") or params.get("description") or "").strip()
    if not prompt:
        return json.dumps({
            "success": False,
            "message": "prompt is required.",
        }, ensure_ascii=False)
    arguments = dict(params)
    arguments["prompt"] = prompt
    result = _capability_result(_invoke_capability("generateImage", arguments))
    markdown = _image_result_markdown(result)
    if markdown:
        result = dict(result)
        result["markdown"] = markdown
    return json.dumps(result, ensure_ascii=False)


def _invoke_document_tool(capability_id: str, params: dict) -> str:
    result = _capability_result(_invoke_capability(capability_id, dict(params)))
    return json.dumps(result, ensure_ascii=False)


def _generate_word(params, **kwargs):
    del kwargs
    return _invoke_document_tool("generateWord", params)


def _generate_pdf(params, **kwargs):
    del kwargs
    return _invoke_document_tool("generatePdf", params)


def _generate_ppt(params, **kwargs):
    del kwargs
    return _invoke_document_tool("generatePpt", params)


def _generate_excel(params, **kwargs):
    del kwargs
    return _invoke_document_tool("generateExcel", params)


def _enqueue_runtime_job(params, **kwargs):
    del kwargs
    kind = int(params.get("kind") or RUNTIME_JOB_KIND_HERMES_GIT_SKILL_INSTALL)
    args = dict(params)
    args.pop("kind", None)
    return json.dumps(_request_json(RUNTIME_JOB_ENDPOINT, {
        "kind": kind,
        "args": args,
    }, timeout=30), ensure_ascii=False)


def _get_runtime_job(params, **kwargs):
    del kwargs
    job_id = str(params.get("jobId") or params.get("id") or "").strip()
    if not job_id:
        return json.dumps({
            "success": False,
            "message": "jobId is required.",
        }, ensure_ascii=False)
    return json.dumps(_request_json(f"{RUNTIME_JOB_ENDPOINT}/{job_id}", None, timeout=30), ensure_ascii=False)


def _document_schema(name: str, description: str, properties: dict, required: list[str]) -> dict:
    return {
        "name": name,
        "description": description,
        "parameters": {
            "type": "object",
            "properties": properties,
            "required": required,
        },
    }


def _register_document_tools(ctx):
    word_properties = {
        "title": {"type": "string", "description": "Document title."},
        "subtitle": {"type": "string", "description": "Optional subtitle."},
        "content": {
            "type": "string",
            "description": "Main document body. Use sections for structured long reports.",
        },
        "sections": {
            "type": "array",
            "description": "Structured sections with heading and content.",
            "items": {
                "type": "object",
                "properties": {
                    "heading": {"type": "string"},
                    "content": {"type": "string"},
                },
            },
        },
    }
    ctx.register_tool(
        name="nas_generate_word",
        toolset="nas_capabilities",
        schema=_document_schema(
            "nas_generate_word",
            "Generate a Word .docx draft through NexusGen. Always use this for Word document deliverables in NexusGen.",
            word_properties,
            ["title"],
        ),
        handler=_generate_word,
        description="Generate Word documents as NexusGen previewable draft artifacts.",
    )
    ctx.register_tool(
        name="nas_generate_pdf",
        toolset="nas_capabilities",
        schema=_document_schema(
            "nas_generate_pdf",
            "Generate a PDF draft through NexusGen. Always use this for PDF deliverables in NexusGen.",
            word_properties,
            ["title"],
        ),
        handler=_generate_pdf,
        description="Generate PDF documents as NexusGen previewable draft artifacts.",
    )
    ctx.register_tool(
        name="nas_generate_ppt",
        toolset="nas_capabilities",
        schema=_document_schema(
            "nas_generate_ppt",
            "Generate a PowerPoint .pptx draft through NexusGen. Always use this for PPT or slide deck deliverables in NexusGen.",
            {
                "title": {"type": "string", "description": "Presentation title."},
                "subtitle": {"type": "string", "description": "Optional subtitle."},
                "subject": {"type": "string", "description": "Optional presentation subject."},
                "slides": {
                    "type": "array",
                    "description": "Slides with title and bullet/content fields.",
                    "items": {
                        "type": "object",
                        "properties": {
                            "title": {"type": "string"},
                            "bullets": {"type": "array", "items": {"type": "string"}},
                            "content": {"type": "string"},
                        },
                    },
                },
            },
            ["title"],
        ),
        handler=_generate_ppt,
        description="Generate PowerPoint documents as NexusGen previewable draft artifacts.",
    )
    ctx.register_tool(
        name="nas_generate_excel",
        toolset="nas_capabilities",
        schema=_document_schema(
            "nas_generate_excel",
            "Generate an Excel .xlsx draft through NexusGen. Always use this for spreadsheet deliverables in NexusGen.",
            {
                "title": {"type": "string", "description": "Workbook title."},
                "sheets": {
                    "type": "array",
                    "description": "Workbook sheets with name, columns, and rows.",
                    "items": {
                        "type": "object",
                        "properties": {
                            "name": {"type": "string"},
                            "columns": {"type": "array", "items": {"type": "string"}},
                            "rows": {"type": "array", "items": {"type": "array"}},
                        },
                    },
                },
            },
            ["title", "sheets"],
        ),
        handler=_generate_excel,
        description="Generate Excel documents as NexusGen previewable draft artifacts.",
    )


def _register_runtime_job_tools(ctx):
    ctx.register_tool(
        name="nas_enqueue_runtime_job",
        toolset="nas_capabilities",
        schema={
            "name": "nas_enqueue_runtime_job",
            "description": (
                "Queue a long-running NexusGen/Hermes runtime job instead of running slow installation "
                "or repository work synchronously. Use kind=1 for Hermes skill installation from a Git repository."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "kind": {
                        "type": "number",
                        "enum": [RUNTIME_JOB_KIND_HERMES_GIT_SKILL_INSTALL],
                        "description": "Runtime job kind. 1 installs Hermes skills from Git.",
                    },
                    "sourceUrl": {
                        "type": "string",
                        "description": "GitHub tree URL or Git repository URL.",
                    },
                    "repoUrl": {
                        "type": "string",
                        "description": "Optional Git repository URL when sourceUrl is not used.",
                    },
                    "ref": {
                        "type": "string",
                        "description": "Optional Git branch, tag, or ref.",
                    },
                    "path": {
                        "type": "string",
                        "description": "Optional repository subdirectory containing one or more SKILL.md files.",
                    },
                },
                "required": ["kind"],
            },
        },
        handler=_enqueue_runtime_job,
        description="Queue long-running Hermes runtime jobs.",
    )
    ctx.register_tool(
        name="nas_get_runtime_job",
        toolset="nas_capabilities",
        schema={
            "name": "nas_get_runtime_job",
            "description": "Get the current status/result of a NexusGen/Hermes runtime job.",
            "parameters": {
                "type": "object",
                "properties": {
                    "jobId": {
                        "type": "string",
                        "description": "Runtime job id returned by nas_enqueue_runtime_job.",
                    },
                },
                "required": ["jobId"],
            },
        },
        handler=_get_runtime_job,
        description="Read runtime job status.",
    )


def register(ctx):
    schema = {
        "name": "nas_generate_image",
        "description": (
            "Generate an image through the NexusGen local image.generate capability. "
            "Use this as the only image generation path in NexusGen and return the NexusGen artifact result."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "prompt": {
                    "type": "string",
                    "description": "Detailed image generation prompt.",
                },
                "size": {
                    "type": "string",
                    "description": "Optional output size or aspect ratio supported by the installed provider.",
                },
                "style": {
                    "type": "string",
                    "description": "Optional visual style guidance.",
                },
            },
            "required": ["prompt"],
        },
    }
    ctx.register_tool(
        name="nas_generate_image",
        toolset="nas_capabilities",
        schema=schema,
        handler=_generate_image,
        description="Generate images through NexusGen runtime capabilities.",
    )
    _register_document_tools(ctx)
    _register_runtime_job_tools(ctx)
