from __future__ import annotations

import asyncio
import json
from typing import Any

from fastapi import Depends, FastAPI, HTTPException, Query, WebSocket, WebSocketDisconnect, status
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

from .antigravity_client import AntigravityBridgeError, AntigravityClient
from .auth import require_bearer_token, verify_token_value
from .config import get_settings
from .input_controller import InputController
from .screen_stream import ScreenCapturer, StreamConfig
from .system_service import get_system_status, launch_allowed_app, list_apps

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


@app.get("/api/antigravity/status")
def antigravity_status(_token: str = Depends(require_bearer_token)) -> dict[str, Any]:
    return AntigravityClient().status()


@app.get("/api/antigravity/conversations")
async def antigravity_list(
    page_size: int = Query(default=20, ge=1, le=100),
    _token: str = Depends(require_bearer_token),
) -> dict[str, Any]:
    client = AntigravityClient()
    try:
        return await client.list_conversations(page_size=page_size)
    except AntigravityBridgeError as exc:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(exc)) from exc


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
    try:
        return await client.create_conversation(prompt=body.prompt, title=body.title, model=body.model)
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
