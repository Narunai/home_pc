from __future__ import annotations

import asyncio
import json
from typing import Any

from fastapi import Depends, FastAPI, HTTPException, Query, WebSocket, WebSocketDisconnect, status
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

from .antigravity_client import AntigravityBridgeError, AntigravityClient
from .auth import require_bearer_token, verify_token_value
from .config import SERVER_ROOT, get_settings
from .input_controller import InputController
from .screen_stream import ScreenCapturer, StreamConfig
from .system_service import (
    create_project,
    get_system_status,
    launch_allowed_app,
    list_apps,
    list_projects,
)

app = FastAPI(
    title="Home PC Bridge (ZeroTier + Antigravity + Touch Stream)",
    version="0.1.0",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


class CreateConversationRequest(BaseModel):
    prompt: str = Field(..., min_length=1, max_length=16000)
    title: str | None = Field(default=None, max_length=200)
    model: str = Field(default="flash")
    project_name: str | None = Field(default=None, max_length=100)


class CreateProjectRequest(BaseModel):
    name: str = Field(..., min_length=1, max_length=64)
    init_git: bool = Field(default=True)
    initial_prompt: str | None = Field(default=None, max_length=8000)


@app.get("/health")
def health() -> dict[str, Any]:
    return {"status": "ok", "service": "home-pc-bridge"}


@app.get("/api/system/status")
def system_status(_token: str = Depends(require_bearer_token)) -> dict[str, Any]:
    return get_system_status()


@app.get("/api/system/apps")
def system_apps(_token: str = Depends(require_bearer_token)) -> dict[str, Any]:
    return {"apps": list_apps()}


@app.post("/api/system/launch/{app_id}")
def system_launch(app_id: str, _token: str = Depends(require_bearer_token)) -> dict[str, Any]:
    try:
        return launch_allowed_app(app_id)
    except KeyError as exc:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=str(exc)) from exc
    except FileNotFoundError as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Executable not found for '{app_id}'. Edit server/config.json with your local path.",
        ) from exc


@app.get("/api/projects")
def api_list_projects(
    q: str = Query(default=""),
    _token: str = Depends(require_bearer_token),
) -> dict[str, Any]:
    return {
        "projects_root": str(get_settings().projects_root),
        "projects": list_projects(query=q),
    }


@app.post("/api/projects")
async def api_create_project(
    body: CreateProjectRequest,
    _token: str = Depends(require_bearer_token),
) -> dict[str, Any]:
    try:
        project = create_project(name=body.name, init_git=body.init_git)
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc
    except FileExistsError as exc:
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail=str(exc)) from exc

    conversation: dict[str, Any] | None = None
    if body.initial_prompt and body.initial_prompt.strip():
        client = AntigravityClient()
        if client.is_configured:
            try:
                full_prompt = f"[Project: {project['name']} | Path: {project['path']}]\n{body.initial_prompt.strip()}"
                conversation = await client.create_conversation(
                    prompt=full_prompt,
                    title=project["name"],
                )
            except AntigravityBridgeError:
                conversation = None
    return {"project": project, "conversation": conversation}


@app.get("/api/antigravity/status")
def antigravity_status(_token: str = Depends(require_bearer_token)) -> dict[str, Any]:
    return AntigravityClient().status()


def _resolve_project_label(project_id: str) -> str:
    if not project_id or project_id == "outside-of-project":
        return "General"
    settings = get_settings()
    if settings.antigravity_project_id and project_id == settings.antigravity_project_id:
        return SERVER_ROOT.parent.name
    return f"Project {project_id[:8]}"


@app.get("/api/antigravity/conversations")
async def antigravity_list(
    page_size: int = Query(default=30, ge=1, le=100),
    q: str = Query(default=""),
    _token: str = Depends(require_bearer_token),
) -> dict[str, Any]:
    client = AntigravityClient()
    try:
        data = await client.list_conversations(page_size=page_size)
    except AntigravityBridgeError as exc:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(exc)) from exc

    convs = data.get("conversations", [])
    needle = q.strip().lower()
    enriched: list[dict[str, Any]] = []
    for conv in convs:
        meta = conv.get("metadata") or {}
        ann = conv.get("annotations") or {}
        st = conv.get("state") or {}
        pid = str(meta.get("projectId", ""))
        label = _resolve_project_label(pid)
        conv["project_label"] = label
        if needle:
            haystack = " ".join(
                [
                    str(ann.get("title", "")),
                    str(st.get("summary", "")),
                    label,
                ]
            ).lower()
            if needle not in haystack:
                continue
        enriched.append(conv)
    data["conversations"] = enriched
    return data


@app.get("/api/antigravity/conversations/{conversation_id}")
async def antigravity_get(
    conversation_id: str,
    _token: str = Depends(require_bearer_token),
) -> dict[str, Any]:
    client = AntigravityClient()
    try:
        return await client.get_conversation(conversation_id)
    except AntigravityBridgeError as exc:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(exc)) from exc


@app.post("/api/antigravity/conversations")
async def antigravity_create(
    body: CreateConversationRequest,
    _token: str = Depends(require_bearer_token),
) -> dict[str, Any]:
    client = AntigravityClient()
    prompt_text = body.prompt.strip()
    if body.project_name and body.project_name.strip():
        proj_path = get_settings().projects_root / body.project_name.strip()
        prompt_text = f"[Project: {body.project_name.strip()} | Path: {proj_path}]\n{prompt_text}"
    try:
        return await client.create_conversation(prompt=prompt_text, title=body.title, model=body.model)
    except AntigravityBridgeError as exc:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(exc)) from exc


@app.websocket("/ws/stream")
async def ws_screen_stream(
    websocket: WebSocket,
    token: str | None = Query(default=None),
    fps: int = Query(default=20),
    quality: int = Query(default=60),
    scale: float = Query(default=0.75),
    monitor: int | None = Query(default=None),
) -> None:
    if not verify_token_value(token):
        await websocket.close(code=status.WS_1008_POLICY_VIOLATION, reason="Invalid token")
        return

    await websocket.accept()
    settings = get_settings()
    cfg = StreamConfig(
        monitor_index=monitor if monitor is not None else settings.stream_monitor,
        fps=fps,
        quality=quality,
        scale=scale,
    ).clamped()

    capturer = ScreenCapturer(monitor_index=cfg.monitor_index)
    controller = InputController()
    rect = capturer.get_monitor_rect()

    await websocket.send_text(
        json.dumps(
            {
                "type": "meta",
                "width": rect.width,
                "height": rect.height,
                "fps": cfg.fps,
                "quality": cfg.quality,
                "scale": cfg.scale,
            }
        )
    )

    stop_event = asyncio.Event()

    async def send_frames() -> None:
        try:
            while not stop_event.is_set():
                frame_bytes, fw, fh = await asyncio.to_thread(
                    capturer.capture_jpeg, cfg.quality, cfg.scale
                )
                await websocket.send_bytes(frame_bytes)
                await asyncio.sleep(1.0 / max(cfg.fps, 1))
        except (WebSocketDisconnect, RuntimeError):
            stop_event.set()

    async def receive_inputs() -> None:
        nonlocal cfg
        try:
            while not stop_event.is_set():
                raw = await websocket.receive_text()
                msg = json.loads(raw)
                if msg.get("type") == "config":
                    cfg = StreamConfig(
                        monitor_index=cfg.monitor_index,
                        fps=int(msg.get("fps", cfg.fps)),
                        quality=int(msg.get("quality", cfg.quality)),
                        scale=float(msg.get("scale", cfg.scale)),
                    ).clamped()
                    continue
                controller.handle_event(msg, rect)
        except (WebSocketDisconnect, RuntimeError):
            stop_event.set()

    sender = asyncio.create_task(send_frames())
    receiver = asyncio.create_task(receive_inputs())
    try:
        await asyncio.wait([sender, receiver], return_when=asyncio.FIRST_COMPLETED)
    finally:
        stop_event.set()
        sender.cancel()
        receiver.cancel()
        controller.release_all()
        capturer.close()
