from __future__ import annotations

import io
import threading
from dataclasses import dataclass

import mss
from PIL import Image, ImageDraw, ImageGrab

from .input_controller import MonitorRect


@dataclass
class StreamConfig:
    monitor_index: int = 1
    fps: int = 20
    quality: int = 90
    scale: float = 1.0

    def clamped(self) -> "StreamConfig":
        return StreamConfig(
            monitor_index=max(0, self.monitor_index),
            fps=min(max(self.fps, 1), 60),
            quality=min(max(self.quality, 20), 98),
            scale=min(max(self.scale, 0.25), 1.0),
        )


def _render_status_frame(message: str, width: int = 960, height: int = 540, quality: int = 65) -> tuple[bytes, int, int]:
    img = Image.new("RGB", (width, height), (15, 23, 42))
    draw = ImageDraw.Draw(img)
    draw.rectangle([24, 24, width - 24, height - 24], outline=(45, 212, 191), width=3)
    y = height // 2 - 48
    for line in message.splitlines():
        draw.text((64, y), line, fill=(226, 232, 240))
        y += 28
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=quality, optimize=False)
    return buf.getvalue(), width, height


class ScreenCapturer:
    """Thread-safe screen capturer using thread-local MSS with PIL ImageGrab fallback."""

    def __init__(self, monitor_index: int = 1) -> None:
        self.monitor_index = monitor_index
        self._local = threading.local()

    def _get_sct(self) -> mss.MSS:
        sct = getattr(self._local, "sct", None)
        if sct is None:
            sct = mss.MSS()
            self._local.sct = sct
        return sct

    def get_monitor_rect(self) -> MonitorRect:
        try:
            with mss.MSS() as sct:
                monitors = sct.monitors
                idx = self.monitor_index if self.monitor_index < len(monitors) else 1
                mon = monitors[idx]
                return MonitorRect(
                    left=int(mon["left"]),
                    top=int(mon["top"]),
                    width=int(mon["width"]),
                    height=int(mon["height"]),
                )
        except Exception:
            return MonitorRect(left=0, top=0, width=1920, height=1080)

    def _grab_image(self) -> Image.Image:
        last_err: Exception | None = None
        try:
            sct = self._get_sct()
            monitors = sct.monitors
            idx = self.monitor_index if self.monitor_index < len(monitors) else 1
            mon = monitors[idx]
            raw = sct.grab(mon)
            return Image.frombytes("RGB", raw.size, raw.bgra, "raw", "BGRX")
        except Exception as exc:
            last_err = exc
            # Reset thread-local handle in case desktop changed
            try:
                old = getattr(self._local, "sct", None)
                if old is not None:
                    old.close()
            except Exception:
                pass
            self._local.sct = None

        try:
            return ImageGrab.grab().convert("RGB")
        except Exception as exc:
            raise RuntimeError(f"Screen capture failed ({last_err}; ImageGrab: {exc})") from exc

    def capture_jpeg(self, quality: int = 90, scale: float = 1.0) -> tuple[bytes, int, int]:
        try:
            img = self._grab_image()
            if scale < 0.99:
                new_w = max(1, int(img.width * scale))
                new_h = max(1, int(img.height * scale))
                img = img.resize((new_w, new_h), Image.Resampling.LANCZOS)

            buf = io.BytesIO()
            # subsampling=0 (4:4:4) keeps text and UI edges razor-sharp like the native monitor
            subsampling = 0 if quality >= 80 else 2
            img.save(buf, format="JPEG", quality=quality, subsampling=subsampling, optimize=False)
            return buf.getvalue(), img.width, img.height
        except Exception as exc:
            return _render_status_frame(
                "Screen capture unavailable on this session.\n"
                f"Reason: {exc}\n\n"
                "Fix: Unlock Windows PC and run server\\start_server.ps1\n"
                "in a normal Windows PowerShell window.",
                quality=quality,
            )

    def close(self) -> None:
        sct = getattr(self._local, "sct", None)
        if sct is not None:
            try:
                sct.close()
            except Exception:
                pass
            self._local.sct = None
