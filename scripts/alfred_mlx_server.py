#!/usr/bin/env python3
"""
Alfred-VL-4B Local OpenAI-Compatible MLX Server (Apple Silicon)
Serves 4-bit MLX Alfred-VL-4B at http://127.0.0.1:18890/v1 with native
streaming `execute_batch` tool_calls for Alfred.app.
"""
import asyncio
import base64
import io
import json
import os
import re
import time
import uuid
from typing import Any, Dict, List, Optional, Tuple

import mlx.core as mx
import uvicorn
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse, StreamingResponse
from PIL import Image
from mlx_vlm import load, stream_generate
from mlx_vlm.prompt_utils import apply_chat_template
from mlx_vlm.utils import load_config

MODEL_PATH = os.environ.get(
    "ALFRED_MLX_MODEL",
    os.path.expanduser("~/.alfred-models/Alfred-VL-4B-4bit-mlx"),
)
MODEL_ID = os.environ.get("ALFRED_MODEL_ID", "Alfred-VL-4B")
HOST = os.environ.get("ALFRED_MLX_HOST", "127.0.0.1")
PORT = int(os.environ.get("ALFRED_MLX_PORT", "18890"))

ALFRED_TRAINED_SYSTEM = (
    'You are Alfred, a fast hands-free macOS desktop agent. Always reply with a single JSON object '
    'matching `execute_batch`: {"ignore":bool,"actions":[...],"done":bool,"need_screenshot":bool,'
    '"escalate_deep":bool,"say":str?}. Prefer pressing listed AX elements by `id` and `label` (`press`) '
    'when an ELEMENTS list is provided; use pixel coordinates `(x, y)` (`click`) on attached screenshots; '
    'use `open_url`, `open_app`, `type_text`, `hotkey`, `key`, `scroll` directly. Leave `say` omitted '
    'after clean actions. Set `ignore`:true only for background side-talk, `sleep_listening`:true only '
    'when told to sleep.'
)

app = FastAPI(title="Alfred-VL-4B MLX Server")
_model = None
_processor = None
_config = None
_gpu_lock = asyncio.Lock()


def ensure_loaded():
    global _model, _processor, _config
    if _model is None:
        t0 = time.perf_counter()
        _model, _processor = load(MODEL_PATH)
        _config = load_config(MODEL_PATH)
        print(
            f"[alfred-mlx] Loaded {MODEL_ID} from {MODEL_PATH} in {time.perf_counter()-t0:.2f}s "
            f"(peak RAM {mx.get_peak_memory()/1e9:.2f} GB)",
            flush=True,
        )
        # Warmup one tiny forward pass so Metal shaders compile before first voice command
        prompt = apply_chat_template(
            _processor,
            _config,
            [
                {"role": "system", "content": ALFRED_TRAINED_SYSTEM},
                {"role": "user", "content": "USER COMMAND: hello"},
            ],
            num_images=0,
            enable_thinking=False,
        )
        for _ in stream_generate(_model, _processor, prompt, max_tokens=8, temperature=0.0):
            pass
        print("[alfred-mlx] Metal warmup complete — ready!", flush=True)


def _decode_data_url_image(url: str) -> Optional[Image.Image]:
    if not url:
        return None
    if url.startswith("data:"):
        _, b64 = url.split(",", 1)
        return Image.open(io.BytesIO(base64.b64decode(b64))).convert("RGB")
    if os.path.exists(url):
        return Image.open(url).convert("RGB")
    return None


def _has_execute_batch_tool(body: Dict[str, Any]) -> bool:
    tools = body.get("tools") or []
    for t in tools:
        fn = (t or {}).get("function") or {}
        if fn.get("name") == "execute_batch":
            return True
    tc = body.get("tool_choice")
    if isinstance(tc, dict) and (tc.get("function") or {}).get("name") == "execute_batch":
        return True
    return False


def _extract_messages_and_images(
    body: Dict[str, Any], use_alfred_system: bool
) -> Tuple[List[Dict[str, str]], List[Image.Image]]:
    raw_msgs = body.get("messages") or []
    cleaned: List[Dict[str, str]] = []
    images: List[Image.Image] = []

    if use_alfred_system:
        cleaned.append({"role": "system", "content": ALFRED_TRAINED_SYSTEM})

    for m in raw_msgs:
        role = m.get("role", "user")
        if role == "system":
            if not use_alfred_system:
                content = m.get("content", "")
                if isinstance(content, list):
                    content = "\n".join(
                        p.get("text", "") for p in content if isinstance(p, dict) and p.get("type") == "text"
                    )
                cleaned.append({"role": "system", "content": str(content)})
            continue

        if role == "assistant":
            tcs = m.get("tool_calls") or []
            if tcs:
                args = ((tcs[0] or {}).get("function") or {}).get("arguments", "")
                if args:
                    cleaned.append({"role": "assistant", "content": str(args)})
                    continue
            content = m.get("content") or ""
            if content:
                cleaned.append({"role": "assistant", "content": str(content)})
            continue

        if role == "tool":
            # Compact tool result into a brief user observation line
            content = m.get("content") or ""
            if isinstance(content, list):
                content = "\n".join(
                    p.get("text", "") for p in content if isinstance(p, dict) and p.get("type") == "text"
                )
            text = str(content).strip()
            if text:
                cleaned.append({"role": "user", "content": f"RESULT: {text[:1200]}"})
            continue

        # user message (may contain text + image_url parts)
        content = m.get("content", "")
        text_parts: List[str] = []
        if isinstance(content, str):
            text_parts.append(content)
        elif isinstance(content, list):
            for part in content:
                if not isinstance(part, dict):
                    continue
                ptype = part.get("type")
                if ptype == "text":
                    text_parts.append(str(part.get("text", "")))
                elif ptype == "image_url":
                    img_obj = part.get("image_url")
                    url = img_obj.get("url", "") if isinstance(img_obj, dict) else str(img_obj or "")
                    img = _decode_data_url_image(url)
                    if img is not None:
                        images.append(img)
        joined = "\n".join(t for t in text_parts if t).strip()
        if joined or images:
            cleaned.append({"role": "user", "content": joined or "Analyze the screenshot and act."})

    # Keep only the latest 1 image to guarantee sub-second prefill on Apple Silicon
    if len(images) > 1:
        images = [images[-1]]

    # Trim very long history to last 6 turns (system + recent context)
    if len(cleaned) > 7:
        sys_part = [c for c in cleaned[:1] if c["role"] == "system"]
        cleaned = sys_part + cleaned[-6:]

    return cleaned, images


def _extract_json_block(text: str) -> str:
    s = text.strip()
    m = re.search(r"\{.*\}", s, re.S)
    return m.group(0) if m else s


@app.on_event("startup")
async def on_startup():
    ensure_loaded()


@app.get("/v1/models")
async def list_models():
    return {
        "object": "list",
        "data": [
            {
                "id": MODEL_ID,
                "object": "model",
                "created": int(time.time()),
                "owned_by": "fieldsignal-alfred-mlx",
            }
        ],
    }


@app.get("/health")
async def health():
    return {"status": "ok", "model": MODEL_ID, "peak_ram_gb": round(mx.get_peak_memory() / 1e9, 2)}


@app.post("/v1/chat/completions")
async def chat_completions(request: Request):
    body = await request.json()
    ensure_loaded()

    stream = bool(body.get("stream", False))
    max_tokens = min(int(body.get("max_tokens") or 160), 512)
    temperature = float(body.get("temperature") or 0.0)
    wants_tool = _has_execute_batch_tool(body)

    msgs, images = _extract_messages_and_images(body, use_alfred_system=wants_tool)
    prompt = apply_chat_template(
        _processor,
        _config,
        msgs,
        num_images=len(images),
        enable_thinking=False,
    )

    cmpl_id = f"chatcmpl-{uuid.uuid4().hex[:16]}"
    call_id = f"call_{uuid.uuid4().hex[:12]}"
    created = int(time.time())

    if not stream:
        async with _gpu_lock:
            t0 = time.perf_counter()
            chunks: List[str] = []
            prompt_toks = 0
            gen_toks = 0
            for resp in stream_generate(
                _model,
                _processor,
                prompt,
                image=images if images else None,
                max_tokens=max_tokens,
                temperature=temperature,
            ):
                chunks.append(resp.text)
                prompt_toks = getattr(resp, "prompt_tokens", prompt_toks)
                gen_toks = getattr(resp, "generation_tokens", gen_toks)
            dt_ms = (time.perf_counter() - t0) * 1000.0
            full_text = "".join(chunks).strip()
            print(
                f"[alfred-mlx] non-stream tool={wants_tool} imgs={len(images)} "
                f"in={prompt_toks} out={gen_toks} total={dt_ms:.0f}ms | {full_text[:120]}",
                flush=True,
            )

        if wants_tool:
            arg_str = _extract_json_block(full_text)
            message = {
                "role": "assistant",
                "content": None,
                "tool_calls": [
                    {
                        "id": call_id,
                        "type": "function",
                        "function": {"name": "execute_batch", "arguments": arg_str},
                    }
                ],
            }
            finish_reason = "tool_calls"
        else:
            message = {"role": "assistant", "content": full_text}
            finish_reason = "stop"

        return JSONResponse(
            {
                "id": cmpl_id,
                "object": "chat.completion",
                "created": created,
                "model": MODEL_ID,
                "choices": [{"index": 0, "message": message, "finish_reason": finish_reason}],
                "usage": {
                    "prompt_tokens": prompt_toks,
                    "completion_tokens": gen_toks,
                    "total_tokens": prompt_toks + gen_toks,
                },
            }
        )

    async def event_stream():
        async with _gpu_lock:
            t0 = time.perf_counter()
            ttft_ms = None
            prompt_toks = 0
            gen_toks = 0
            buf: List[str] = []

            if wants_tool:
                # Initial tool_call header chunk
                header = {
                    "id": cmpl_id,
                    "object": "chat.completion.chunk",
                    "created": created,
                    "model": MODEL_ID,
                    "choices": [
                        {
                            "index": 0,
                            "delta": {
                                "role": "assistant",
                                "content": None,
                                "tool_calls": [
                                    {
                                        "index": 0,
                                        "id": call_id,
                                        "type": "function",
                                        "function": {"name": "execute_batch", "arguments": ""},
                                    }
                                ],
                            },
                            "finish_reason": None,
                        }
                    ],
                }
                yield f"data: {json.dumps(header)}\n\n"

            gen = stream_generate(
                _model,
                _processor,
                prompt,
                image=images if images else None,
                max_tokens=max_tokens,
                temperature=temperature,
            )
            started_json = not wants_tool
            for resp in gen:
                if await request.is_disconnected():
                    print("[alfred-mlx] client disconnected, aborted generation", flush=True)
                    return
                tok = resp.text
                prompt_toks = getattr(resp, "prompt_tokens", prompt_toks)
                gen_toks = getattr(resp, "generation_tokens", gen_toks)
                if not tok:
                    continue
                if ttft_ms is None:
                    ttft_ms = (time.perf_counter() - t0) * 1000.0
                buf.append(tok)

                if wants_tool:
                    if not started_json:
                        idx = tok.find("{")
                        if idx == -1:
                            continue
                        tok = tok[idx:]
                        started_json = True
                    chunk = {
                        "id": cmpl_id,
                        "object": "chat.completion.chunk",
                        "created": created,
                        "model": MODEL_ID,
                        "choices": [
                            {
                                "index": 0,
                                "delta": {
                                    "tool_calls": [
                                        {"index": 0, "function": {"arguments": tok}}
                                    ]
                                },
                                "finish_reason": None,
                            }
                        ],
                    }
                else:
                    chunk = {
                        "id": cmpl_id,
                        "object": "chat.completion.chunk",
                        "created": created,
                        "model": MODEL_ID,
                        "choices": [{"index": 0, "delta": {"content": tok}, "finish_reason": None}],
                    }
                yield f"data: {json.dumps(chunk)}\n\n"
                await asyncio.sleep(0)

            dt_ms = (time.perf_counter() - t0) * 1000.0
            full_text = "".join(buf).strip()
            print(
                f"[alfred-mlx] stream tool={wants_tool} imgs={len(images)} "
                f"in={prompt_toks} out={gen_toks} ttft={ttft_ms or dt_ms:.0f}ms total={dt_ms:.0f}ms | {full_text[:120]}",
                flush=True,
            )

            done_chunk = {
                "id": cmpl_id,
                "object": "chat.completion.chunk",
                "created": created,
                "model": MODEL_ID,
                "choices": [
                    {
                        "index": 0,
                        "delta": {},
                        "finish_reason": "tool_calls" if wants_tool else "stop",
                    }
                ],
                "usage": {
                    "prompt_tokens": prompt_toks,
                    "completion_tokens": gen_toks,
                    "total_tokens": prompt_toks + gen_toks,
                },
            }
            yield f"data: {json.dumps(done_chunk)}\n\n"
            yield "data: [DONE]\n\n"

    return StreamingResponse(event_stream(), media_type="text/event-stream")


if __name__ == "__main__":
    uvicorn.run(app, host=HOST, port=PORT, log_level="warning")
