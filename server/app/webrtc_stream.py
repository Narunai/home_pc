from __future__ import annotations

import asyncio
import fractions
import json
import time
from typing import Any

from PIL import Image, ImageDraw

from .config import get_settings
from .input_controller import InputController, MonitorRect
from .screen_stream import ScreenCapturer

try:
    from aiortc import (
        RTCConfiguration,
        RTCIceServer,
        RTCPeerConnection,
        RTCRtpSender,
        RTCSessionDescription,
        VideoStreamTrack,
    )
    from av import VideoFrame

    WEBRTC_AVAILABLE = True
except Exception:
    WEBRTC_AVAILABLE = False
    VideoStreamTrack = object  # type: ignore[misc,assignment]


def build_ice_servers_json() -> list[dict[str, Any]]:
    settings = get_settings()
    servers: list[dict[str, Any]] = []
    if settings.stun_url:
        servers.append({"urls": [settings.stun_url]})
    if settings.turn_url:
        entry: dict[str, Any] = {"urls": [settings.turn_url]}
        if settings.turn_username:
            entry["username"] = settings.turn_username
        if settings.turn_password:
            entry["credential"] = settings.turn_password
        servers.append(entry)
    return servers


def _build_rtc_config() -> Any:
    ice_servers = []
    for item in build_ice_servers_json():
        ice_servers.append(
            RTCIceServer(
                urls=item["urls"],
                username=item.get("username"),
                credential=item.get("credential"),
            )
        )
    return RTCConfiguration(iceServers=ice_servers)


def _even(n: int) -> int:
    return max(2, (n // 2) * 2)


def _fallback_error_image(message: str, w: int = 960, h: int = 540) -> Image.Image:
    img = Image.new("RGB", (w, h), (15, 23, 42))
    draw = ImageDraw.Draw(img)
    draw.rectangle([20, 20, w - 20, h - 20], outline=(45, 212, 191), width=3)
    y = h // 2 - 40
    for line in message.splitlines():
        draw.text((48, y), line, fill=(226, 232, 240))
        y += 26
    return img


class ScreenVideoTrack(VideoStreamTrack):  # type: ignore[misc]
    """Low-latency desktop video track encoded as H.264 over WebRTC UDP."""

    kind = "video"

    def __init__(self, monitor_index: int = 1, fps: int = 30, scale: float = 1.0) -> None:
        super().__init__()
        self.capturer = ScreenCapturer(monitor_index=monitor_index)
        self.fps = min(max(fps, 5), 60)
        self.scale = min(max(scale, 0.35), 1.0)
        self._start_time: float | None = None
        self._frame_index = 0
        self._time_base = fractions.Fraction(1, 90000)

    def _capture_rgb_image(self) -> Image.Image:
        try:
            img = self.capturer._grab_image()
            if self.scale < 0.99:
                w = _even(int(img.width * self.scale))
                h = _even(int(img.height * self.scale))
                img = img.resize((w, h), Image.Resampling.BILINEAR)
            elif img.width % 2 != 0 or img.height % 2 != 0:
                img = img.crop((0, 0, _even(img.width), _even(img.height)))
            return img
        except Exception as exc:
            return _fallback_error_image(
                f"Screen capture unavailable:\n{exc}\nRun HomePC_App.bat on PC desktop."
            )

    async def recv(self) -> Any:
        now = time.monotonic()
        if self._start_time is None:
            self._start_time = now
        else:
            target = self._start_time + (self._frame_index / self.fps)
            wait = target - now
            if wait > 0:
                await asyncio.sleep(wait)

        img = await asyncio.to_thread(self._capture_rgb_image)
        frame = VideoFrame.from_image(img)
        pts = int((time.monotonic() - self._start_time) * 90000)
        frame.pts = pts
        frame.time_base = self._time_base
        self._frame_index += 1
        return frame

    def stop(self) -> None:
        self.capturer.close()
        super().stop()


class WebRTCManager:
    def __init__(self) -> None:
        self._pcs: set[Any] = set()

    def status(self) -> dict[str, Any]:
        ice = build_ice_servers_json()
        return {
            "available": WEBRTC_AVAILABLE,
            "active_peers": len(self._pcs),
            "preferred_codec": "H264",
            "ice_servers": ice,
            "turn_configured": bool(get_settings().turn_url),
        }

    async def handle_offer(
        self,
        sdp: str,
        sdp_type: str,
        fps: int = 30,
        scale: float = 1.0,
        monitor: int | None = None,
    ) -> dict[str, Any]:
        if not WEBRTC_AVAILABLE:
            raise RuntimeError("aiortc is not installed on the server.")

        settings = get_settings()
        mon_idx = monitor if monitor is not None else settings.stream_monitor
        pc = RTCPeerConnection(configuration=_build_rtc_config())
        self._pcs.add(pc)

        track = ScreenVideoTrack(monitor_index=mon_idx, fps=fps, scale=scale)
        rect: MonitorRect = track.capturer.get_monitor_rect()
        controller = InputController()

        sender = pc.addTrack(track)

        # Prefer H.264 for crisp hardware-decoded playback on Android
        try:
            caps = RTCRtpSender.getCapabilities("video")
            if caps and caps.codecs:
                h264_codecs = [c for c in caps.codecs if c.mimeType.lower() == "video/h264"]
                other_codecs = [c for c in caps.codecs if c.mimeType.lower() != "video/h264"]
                if h264_codecs:
                    for transceiver in pc.getTransceivers():
                        if transceiver.sender == sender:
                            transceiver.setCodecPreferences(h264_codecs + other_codecs)
                            break
        except Exception:
            pass

        @pc.on("datachannel")
        def on_datachannel(channel: Any) -> None:
            @channel.on("message")
            def on_message(raw: Any) -> None:
                if not isinstance(raw, str):
                    return
                try:
                    msg = json.loads(raw)
                    if msg.get("type") == "config":
                        if "fps" in msg:
                            track.fps = min(max(int(msg["fps"]), 5), 60)
                        if "scale" in msg:
                            track.scale = min(max(float(msg["scale"]), 0.35), 1.0)
                        return
                    controller.handle_event(msg, rect)
                except Exception:
                    pass

        @pc.on("connectionstatechange")
        async def on_state_change() -> None:
            if pc.connectionState in ("failed", "closed", "disconnected"):
                controller.release_all()
                track.stop()
                self._pcs.discard(pc)
                try:
                    await pc.close()
                except Exception:
                    pass

        await pc.setRemoteDescription(RTCSessionDescription(sdp=sdp, type=sdp_type))
        answer = await pc.createAnswer()
        await pc.setLocalDescription(answer)

        # Wait briefly for ICE gathering so the returned SDP carries candidates (non-trickle)
        deadline = time.monotonic() + 3.0
        while pc.iceGatheringState != "complete" and time.monotonic() < deadline:
            await asyncio.sleep(0.05)

        return {
            "sdp": pc.localDescription.sdp,
            "type": pc.localDescription.type,
            "width": rect.width,
            "height": rect.height,
            "codec": "H264",
        }

    async def close_all(self) -> None:
        pcs = list(self._pcs)
        self._pcs.clear()
        await asyncio.gather(*(pc.close() for pc in pcs), return_exceptions=True)


webrtc_manager = WebRTCManager()
