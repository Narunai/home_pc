from __future__ import annotations

import asyncio
import json
import time
from typing import Any

from fastapi import WebSocket


class PhoneMirrorHub:
    """Relays live JPEG frames pushed from an Android phone to PC desktop viewers."""

    def __init__(self) -> None:
        self._viewers: set[WebSocket] = set()
        self._publisher: WebSocket | None = None
        self._publisher_ip: str = ""
        self._latest_frame: bytes | None = None
        self._frame_count: int = 0
        self._connected_at: float = 0.0
        self._last_frame_at: float = 0.0
        self._lock = asyncio.Lock()

    def status(self) -> dict[str, Any]:
        return {
            "sharing": self._publisher is not None,
            "publisher_ip": self._publisher_ip,
            "viewer_count": len(self._viewers),
            "frame_count": self._frame_count,
            "last_frame_age_sec": round(time.time() - self._last_frame_at, 2)
            if self._last_frame_at > 0
            else None,
        }

    async def set_publisher(self, ws: WebSocket, client_ip: str) -> None:
        async with self._lock:
            old = self._publisher
            self._publisher = ws
            self._publisher_ip = client_ip
            self._frame_count = 0
            self._connected_at = time.time()
        if old is not None and old is not ws:
            try:
                await old.close()
            except Exception:
                pass
        await self._broadcast_status()

    async def clear_publisher(self, ws: WebSocket) -> None:
        changed = False
        async with self._lock:
            if self._publisher is ws:
                self._publisher = None
                self._publisher_ip = ""
                changed = True
        if changed:
            await self._broadcast_status()

    async def add_viewer(self, ws: WebSocket) -> None:
        async with self._lock:
            self._viewers.add(ws)
            latest = self._latest_frame
        await ws.send_text(json.dumps({"type": "status", **self.status()}))
        if latest and self._publisher is not None:
            try:
                await ws.send_bytes(latest)
            except Exception:
                pass

    async def remove_viewer(self, ws: WebSocket) -> None:
        async with self._lock:
            self._viewers.discard(ws)

    async def publish_frame(self, frame: bytes) -> None:
        self._latest_frame = frame
        self._frame_count += 1
        self._last_frame_at = time.time()
        viewers = list(self._viewers)
        if not viewers:
            return
        dead: list[WebSocket] = []
        for viewer in viewers:
            try:
                await asyncio.wait_for(viewer.send_bytes(frame), timeout=0.25)
            except Exception:
                dead.append(viewer)
        if dead:
            async with self._lock:
                for d in dead:
                    self._viewers.discard(d)

    async def _broadcast_status(self) -> None:
        payload = json.dumps({"type": "status", **self.status()})
        viewers = list(self._viewers)
        dead: list[WebSocket] = []
        for viewer in viewers:
            try:
                await viewer.send_text(payload)
            except Exception:
                dead.append(viewer)
        if dead:
            async with self._lock:
                for d in dead:
                    self._viewers.discard(d)


phone_mirror_hub = PhoneMirrorHub()
