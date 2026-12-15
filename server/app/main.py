from __future__ import annotations

import asyncio
import json
from typing import Any

from fastapi import Depends, FastAPI, HTTPException, Query, Request, WebSocket, WebSocketDisconnect, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field

from .antigravity_client import AntigravityBridgeError, AntigravityClient
from .auth import require_bearer_token, verify_token_value
from .config import SERVER_ROOT, get_settings
from .input_controller import InputController
from .phone_mirror import phone_mirror_hub
from .screen_stream import ScreenCapturer, StreamConfig
from .webrtc_stream import webrtc_manager
from .system_service import (
    add_allowed_app,
    create_project,
    get_system_status,
    launch_allowed_app,
    list_apps,
    list_projects,
    remove_allowed_app,
)
from .transcript_service import build_project_name_map, get_conversation_messages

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
    project_id: str | None = Field(default=None, max_length=128)


class UpdateConversationRequest(BaseModel):
    title: str | None = Field(default=None, max_length=200)
    pinned: bool | None = None
    starred: bool | None = None
    archived: bool | None = None


class CreateProjectRequest(BaseModel):
    name: str = Field(..., min_length=1, max_length=64)
    init_git: bool = Field(default=True)
    initial_prompt: str | None = Field(default=None, max_length=8000)


class AddAppRequest(BaseModel):
    name: str = Field(..., min_length=1, max_length=80)
    command: str = Field(..., min_length=1, max_length=500)
    icon: str = Field(default="apps", max_length=40)


class WebRTCOfferRequest(BaseModel):
    sdp: str = Field(..., min_length=10)
    type: str = Field(default="offer")
    fps: int = Field(default=30, ge=5, le=60)
    scale: float = Field(default=1.0, ge=0.35, le=1.0)
    monitor: int | None = None


def _pc_app_html() -> str:
    html_path = SERVER_ROOT / "static" / "pc_app.html"
    if html_path.exists():
        return html_path.read_text(encoding="utf-8")
    return "<h1>Home PC Studio UI missing</h1>"


@app.get("/", response_class=HTMLResponse)
@app.get("/phone-view", response_class=HTMLResponse)
def pc_desktop_app_page() -> HTMLResponse:
    return HTMLResponse(content=_pc_app_html())


@app.get("/local/bootstrap")
def local_bootstrap(request: Request) -> dict[str, Any]:
    client_host = request.client.host if request.client else ""
    if client_host not in ("127.0.0.1", "::1", "localhost"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Bootstrap is only accessible from the local PC.",
        )
    settings = get_settings()
    return {
        "api_token": settings.api_token,
        "port": settings.port,
        "projects_root": str(settings.projects_root),
        "aws_host": settings.aws_host,
    }


@app.get("/health")
def health() -> dict[str, Any]:
    return {"status": "ok", "service": "home-pc-bridge"}


@app.get("/api/system/status")
def system_status(_token: str = Depends(require_bearer_token)) -> dict[str, Any]:
    return get_system_status()


@app.get("/api/system/apps")
def system_apps(_token: str = Depends(require_bearer_token)) -> dict[str, Any]:
    return {"apps": list_apps()}


@app.post("/api/system/apps")
def system_add_app(body: AddAppRequest, _token: str = Depends(require_bearer_token)) -> dict[str, Any]:
    try:
        return {"app": add_allowed_app(body.name, body.command, body.icon)}
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc


@app.delete("/api/system/apps/{app_id}")
def system_delete_app(app_id: str, _token: str = Depends(require_bearer_token)) -> dict[str, Any]:
    removed = remove_allowed_app(app_id)
    if not removed:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="App not found")
    return {"deleted": True, "id": app_id}


@app.get("/api/phone-mirror/status")
def phone_mirror_status(_token: str = Depends(require_bearer_token)) -> dict[str, Any]:
    return phone_mirror_hub.status()


@app.get("/api/webrtc/config")
def webrtc_config(_token: str = Depends(require_bearer_token)) -> dict[str, Any]:
    return webrtc_manager.status()


@app.post("/api/webrtc/offer")
async def webrtc_offer(
    body: WebRTCOfferRequest,
    _token: str = Depends(require_bearer_token),
) -> dict[str, Any]:
    try:
        return await webrtc_manager.handle_offer(
            sdp=body.sdp,
            sdp_type=body.type,
            fps=body.fps,
            scale=body.scale,
            monitor=body.monitor,
        )
    except Exception as exc:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"WebRTC handshake failed: {exc}",
        ) from exc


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


def _resolve_project_label(project_id: str, project_map: dict[str, str]) -> str:
    if not project_id or project_id == "outside-of-project":
        return "General"
    if project_id in project_map:
        return project_map[project_id]
    settings = get_settings()
    if settings.antigravity_project_id and project_id == settings.antigravity_project_id:
        return SERVER_ROOT.parent.name
    return f"Project {project_id[:8]}"


@app.get("/api/antigravity/conversations")
async def antigravity_list(
    page_size: int = Query(default=50, ge=1, le=100),
    q: str = Query(default=""),
    project: str = Query(default=""),
    status_filter: str = Query(default="", alias="status"),
    include_archived: bool = Query(default=False),
    _token: str = Depends(require_bearer_token),
) -> dict[str, Any]:
    client = AntigravityClient()
    try:
        data = await client.list_conversations(page_size=page_size, include_archived=include_archived)
    except AntigravityBridgeError as exc:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(exc)) from exc

    project_map = build_project_name_map()
    convs = data.get("conversations", [])
    needle = q.strip().lower()
    proj_filter = project.strip().lower()
    st_filter = status_filter.strip().lower()

    project_counts: dict[str, dict[str, Any]] = {}
    enriched_all: list[dict[str, Any]] = []

    for conv in convs:
        meta = conv.get("metadata") or {}
        ann = conv.get("annotations") or {}
        st = conv.get("state") or {}
        pid = str(meta.get("projectId", ""))
        label = _resolve_project_label(pid, project_map)
        run_state = str(st.get("runState", "RUN_STATE_IDLE"))
        is_running = "RUNNING" in run_state

        conv["project_label"] = label
        conv["project_id"] = pid

        entry = project_counts.setdefault(
            label,
            {"name": label, "project_id": pid, "count": 0, "running_count": 0},
        )
        entry["count"] += 1
        if is_running:
            entry["running_count"] += 1
        enriched_all.append(conv)

    filtered: list[dict[str, Any]] = []
    for conv in enriched_all:
        ann = conv.get("annotations") or {}
        st = conv.get("state") or {}
        label = str(conv.get("project_label", "General"))
        pid = str(conv.get("project_id", ""))
        run_state = str(st.get("runState", "RUN_STATE_IDLE"))

        if proj_filter and proj_filter != label.lower() and proj_filter != pid.lower():
            continue
        if st_filter == "running" and "RUNNING" not in run_state:
            continue
        if st_filter == "pinned" and not ann.get("pinned"):
            continue
        if st_filter == "starred" and not ann.get("starred"):
            continue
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
        filtered.append(conv)

    # Sort pinned first, keeping recency order within each bucket
    filtered.sort(key=lambda c: 0 if (c.get("annotations") or {}).get("pinned") else 1)

    projects_summary = sorted(
        project_counts.values(),
        key=lambda x: (-x["running_count"], -x["count"], x["name"].lower()),
    )
    data["conversations"] = filtered
    data["projects_summary"] = projects_summary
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


@app.get("/api/antigravity/conversations/{conversation_id}/messages")
async def antigravity_messages(
    conversation_id: str,
    limit: int = Query(default=120, ge=1, le=500),
    _token: str = Depends(require_bearer_token),
) -> dict[str, Any]:
    client = AntigravityClient()
    project_map = build_project_name_map()
    conversation: dict[str, Any] = {}
    if client.is_configured:
        try:
            conversation = await client.get_conversation(conversation_id)
            pid = str((conversation.get("metadata") or {}).get("projectId", ""))
            conversation["project_label"] = _resolve_project_label(pid, project_map)
        except AntigravityBridgeError:
            conversation = {}

    try:
        messages = get_conversation_messages(conversation_id, limit=limit)
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc

    return {
        "conversation_id": conversation_id,
        "conversation": conversation,
        "messages": messages,
    }


@app.patch("/api/antigravity/conversations/{conversation_id}")
async def antigravity_update(
    conversation_id: str,
    body: UpdateConversationRequest,
    _token: str = Depends(require_bearer_token),
) -> dict[str, Any]:
    annotations: dict[str, Any] = {}
    if body.title is not None:
        annotations["title"] = body.title
    if body.pinned is not None:
        annotations["pinned"] = body.pinned
    if body.starred is not None:
        annotations["starred"] = body.starred
    if body.archived is not None:
        annotations["archived"] = body.archived
    if not annotations:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="No fields to update")

    client = AntigravityClient()
    try:
        return await client.update_conversation(conversation_id, annotations)
    except AntigravityBridgeError as exc:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(exc)) from exc


@app.post("/api/antigravity/conversations")
async def antigravity_create(
    body: CreateConversationRequest,
    _token: str = Depends(require_bearer_token),
) -> dict[str, Any]:
    client = AntigravityClient()
    prompt_text = body.prompt.strip()
    resolved_project_id = body.project_id

    if body.project_name and body.project_name.strip() and body.project_name.strip() != "General":
        pname = body.project_name.strip()
        # Try matching existing Antigravity project_id by folder name
        if not resolved_project_id:
            pmap = build_project_name_map()
            for pid, label in pmap.items():
                if label.lower() == pname.lower() and pid != "outside-of-project":
                    resolved_project_id = pid
                    break
        proj_path = get_settings().projects_root / pname
        if proj_path.exists():
            prompt_text = f"[Project: {pname} | Path: {proj_path}]\n{prompt_text}"
        else:
            prompt_text = f"[Project: {pname}]\n{prompt_text}"
    try:
        return await client.create_conversation(
            prompt=prompt_text,
            title=body.title,
            model=body.model,
            project_id=resolved_project_id,
        )
    except AntigravityBridgeError as exc:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(exc)) from exc


@app.websocket("/ws/stream")
async def ws_screen_stream(
    websocket: WebSocket,
    token: str | None = Query(default=None),
    fps: int = Query(default=20),
    quality: int = Query(default=90),
    scale: float = Query(default=1.0),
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
        except (WebSocketDisconnect, RuntimeError, asyncio.CancelledError):
            stop_event.set()
        except Exception as exc:
            print(f"[ws/stream] send_frames error: {exc}")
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


@app.websocket("/ws/phone-mirror/push")
async def ws_phone_mirror_push(
    websocket: WebSocket,
    token: str | None = Query(default=None),
) -> None:
    if not verify_token_value(token):
        await websocket.close(code=status.WS_1008_POLICY_VIOLATION, reason="Invalid token")
        return

    await websocket.accept()
    client_ip = websocket.client.host if websocket.client else "unknown"
    await phone_mirror_hub.set_publisher(websocket, client_ip)
    try:
        while True:
            msg = await websocket.receive()
            if msg.get("type") == "websocket.disconnect":
                break
            data = msg.get("bytes")
            if data:
                await phone_mirror_hub.publish_frame(data)
    except (WebSocketDisconnect, RuntimeError):
        pass
    finally:
        await phone_mirror_hub.clear_publisher(websocket)


@app.websocket("/ws/phone-mirror/view")
async def ws_phone_mirror_view(
    websocket: WebSocket,
    token: str | None = Query(default=None),
) -> None:
    client_host = websocket.client.host if websocket.client else ""
    is_local = client_host in ("127.0.0.1", "::1", "localhost")
    if not is_local and not verify_token_value(token):
        await websocket.close(code=status.WS_1008_POLICY_VIOLATION, reason="Invalid token")
        return

    await websocket.accept()
    await phone_mirror_hub.add_viewer(websocket)
    try:
        while True:
            await websocket.receive_text()
    except (WebSocketDisconnect, RuntimeError):
        pass
    finally:
        await phone_mirror_hub.remove_viewer(websocket)
