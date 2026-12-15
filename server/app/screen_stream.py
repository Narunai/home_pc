from __future__ import annotations

import io
from dataclasses import dataclass

import mss
from PIL import Image

from .input_controller import MonitorRect


@dataclass
class StreamConfig:
    monitor_index: int = 1
    fps: int = 20
    quality: int = 60
    scale: float = 0.75

    def clamped(self) -> "StreamConfig":
        return StreamConfig(
            monitor_index=max(0, self.monitor_index),
            fps=min(max(self.fps, 1), 60),
            quality=min(max(self.quality, 20), 95),
            scale=min(max(self.scale, 0.25), 1.0),
        )


class ScreenCapturer:
    def __init__(self, monitor_index: int = 1) -> None:
        self._sct = mss.mss()
        self.monitor_index = monitor_index

    def get_monitor_rect(self) -> MonitorRect:
        monitors = self._sct.monitors
        idx = self.monitor_index if self.monitor_index < len(monitors) else 1
        mon = monitors[idx]
        return MonitorRect(
            left=int(mon["left"]),
            top=int(mon["top"]),
            width=int(mon["width"]),
            height=int(mon["height"]),
        )

    def capture_jpeg(self, quality: int = 60, scale: float = 0.75) -> tuple[bytes, int, int]:
        monitors = self._sct.monitors
        idx = self.monitor_index if self.monitor_index < len(monitors) else 1
        mon = monitors[idx]
        raw = self._sct.grab(mon)
        img = Image.frombytes("RGB", raw.size, raw.bgra, "raw", "BGRX")

        if scale < 0.99:
            new_w = max(1, int(img.width * scale))
            new_h = max(1, int(img.height * scale))
            img = img.resize((new_w, new_h), Image.Resampling.BILINEAR)

        buf = io.BytesIO()
        img.save(buf, format="JPEG", quality=quality, optimize=False)
        return buf.getvalue(), img.width, img.height

    def close(self) -> None:
        self._sct.close()
