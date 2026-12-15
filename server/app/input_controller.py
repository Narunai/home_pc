from __future__ import annotations

import ctypes
import sys
from dataclasses import dataclass
from typing import Any

IS_WINDOWS = sys.platform == "win32"

# Win32 mouse_event flags
MOUSEEVENTF_LEFTDOWN = 0x0002
MOUSEEVENTF_LEFTUP = 0x0004
MOUSEEVENTF_RIGHTDOWN = 0x0008
MOUSEEVENTF_RIGHTUP = 0x0010
MOUSEEVENTF_WHEEL = 0x0800

# Win32 SendInput keyboard flags
INPUT_KEYBOARD = 1
KEYEVENTF_KEYUP = 0x0002
KEYEVENTF_UNICODE = 0x0004

SPECIAL_KEYS: dict[str, int] = {
    "backspace": 0x08,
    "tab": 0x09,
    "enter": 0x0D,
    "escape": 0x1B,
    "esc": 0x1B,
    "space": 0x20,
    "left": 0x25,
    "up": 0x26,
    "right": 0x27,
    "down": 0x28,
    "delete": 0x2E,
}


@dataclass
class MonitorRect:
    left: int
    top: int
    width: int
    height: int


def map_normalized_point(nx: float, ny: float, rect: MonitorRect) -> tuple[int, int]:
    """Clamp normalized (0..1, 0..1) coordinates and map to screen pixels."""
    cx = min(max(float(nx), 0.0), 1.0)
    cy = min(max(float(ny), 0.0), 1.0)
    px = rect.left + int(round(cx * max(rect.width - 1, 1)))
    py = rect.top + int(round(cy * max(rect.height - 1, 1)))
    return px, py


if IS_WINDOWS:
    _user32 = ctypes.windll.user32
    _ULONG_PTR = ctypes.c_uint64 if ctypes.sizeof(ctypes.c_void_p) == 8 else ctypes.c_uint32

    class _MOUSEINPUT(ctypes.Structure):
        _fields_ = [
            ("dx", ctypes.c_long),
            ("dy", ctypes.c_long),
            ("mouseData", ctypes.c_ulong),
            ("dwFlags", ctypes.c_ulong),
            ("time", ctypes.c_ulong),
            ("dwExtraInfo", _ULONG_PTR),
        ]

    class _KEYBDINPUT(ctypes.Structure):
        _fields_ = [
            ("wVk", ctypes.c_ushort),
            ("wScan", ctypes.c_ushort),
            ("dwFlags", ctypes.c_ulong),
            ("time", ctypes.c_ulong),
            ("dwExtraInfo", _ULONG_PTR),
        ]

    class _HARDWAREINPUT(ctypes.Structure):
        _fields_ = [
            ("uMsg", ctypes.c_ulong),
            ("wParamL", ctypes.c_ushort),
            ("wParamH", ctypes.c_ushort),
        ]

    class _INPUT_UNION(ctypes.Union):
        _fields_ = [
            ("mi", _MOUSEINPUT),
            ("ki", _KEYBDINPUT),
            ("hi", _HARDWAREINPUT),
        ]

    class _INPUT(ctypes.Structure):
        _fields_ = [("type", ctypes.c_ulong), ("union", _INPUT_UNION)]


class InputController:
    """Translates mobile touch tap/drag and keyboard events to Windows input."""

    def __init__(self, dry_run: bool = False) -> None:
        self.dry_run = dry_run or not IS_WINDOWS
        self._is_dragging = False

    def _set_cursor(self, x: int, y: int) -> None:
        if not self.dry_run:
            _user32.SetCursorPos(x, y)

    def _mouse_event(self, flags: int, data: int = 0) -> None:
        if not self.dry_run:
            _user32.mouse_event(flags, 0, 0, data, 0)

    def _send_vk(self, vk_code: int) -> None:
        if self.dry_run:
            return
        down = _INPUT(
            type=INPUT_KEYBOARD,
            union=_INPUT_UNION(
                ki=_KEYBDINPUT(wVk=vk_code, wScan=0, dwFlags=0, time=0, dwExtraInfo=0)
            ),
        )
        up = _INPUT(
            type=INPUT_KEYBOARD,
            union=_INPUT_UNION(
                ki=_KEYBDINPUT(
                    wVk=vk_code, wScan=0, dwFlags=KEYEVENTF_KEYUP, time=0, dwExtraInfo=0
                )
            ),
        )
        arr = (_INPUT * 2)(down, up)
        _user32.SendInput(2, ctypes.byref(arr), ctypes.sizeof(_INPUT))

    def _send_unicode_char(self, ch: str) -> None:
        if self.dry_run:
            return
        # Encode as UTF-16LE code units so Thai, emoji, and ASCII all work cleanly on Windows
        utf16 = ch.encode("utf-16-le")
        units = [int.from_bytes(utf16[i : i + 2], "little") for i in range(0, len(utf16), 2)]
        events: list[_INPUT] = []
        for code in units:
            events.append(
                _INPUT(
                    type=INPUT_KEYBOARD,
                    union=_INPUT_UNION(
                        ki=_KEYBDINPUT(
                            wVk=0, wScan=code, dwFlags=KEYEVENTF_UNICODE, time=0, dwExtraInfo=0
                        )
                    ),
                )
            )
            events.append(
                _INPUT(
                    type=INPUT_KEYBOARD,
                    union=_INPUT_UNION(
                        ki=_KEYBDINPUT(
                            wVk=0,
                            wScan=code,
                            dwFlags=KEYEVENTF_UNICODE | KEYEVENTF_KEYUP,
                            time=0,
                            dwExtraInfo=0,
                        )
                    ),
                )
            )
        arr = (_INPUT * len(events))(*events)
        _user32.SendInput(len(events), ctypes.byref(arr), ctypes.sizeof(_INPUT))

    def handle_event(self, payload: dict[str, Any], rect: MonitorRect) -> dict[str, Any]:
        action = str(payload.get("type", "")).lower()

        if action == "down":
            x, y = map_normalized_point(payload.get("x", 0.5), payload.get("y", 0.5), rect)
            self._set_cursor(x, y)
            self._mouse_event(MOUSEEVENTF_LEFTDOWN)
            self._is_dragging = True
            return {"ok": True, "action": "down", "x": x, "y": y}

        if action == "move":
            x, y = map_normalized_point(payload.get("x", 0.5), payload.get("y", 0.5), rect)
            self._set_cursor(x, y)
            return {"ok": True, "action": "move", "x": x, "y": y}

        if action == "up":
            x, y = map_normalized_point(payload.get("x", 0.5), payload.get("y", 0.5), rect)
            self._set_cursor(x, y)
            if self._is_dragging:
                self._mouse_event(MOUSEEVENTF_LEFTUP)
                self._is_dragging = False
            return {"ok": True, "action": "up", "x": x, "y": y}

        if action == "double_click":
            x, y = map_normalized_point(payload.get("x", 0.5), payload.get("y", 0.5), rect)
            self._set_cursor(x, y)
            self._mouse_event(MOUSEEVENTF_LEFTDOWN)
            self._mouse_event(MOUSEEVENTF_LEFTUP)
            self._mouse_event(MOUSEEVENTF_LEFTDOWN)
            self._mouse_event(MOUSEEVENTF_LEFTUP)
            self._is_dragging = False
            return {"ok": True, "action": "double_click", "x": x, "y": y}

        if action == "right_click":
            x, y = map_normalized_point(payload.get("x", 0.5), payload.get("y", 0.5), rect)
            self._set_cursor(x, y)
            self._mouse_event(MOUSEEVENTF_RIGHTDOWN)
            self._mouse_event(MOUSEEVENTF_RIGHTUP)
            return {"ok": True, "action": "right_click", "x": x, "y": y}

        if action == "scroll":
            delta = int(payload.get("delta", 0))
            self._mouse_event(MOUSEEVENTF_WHEEL, delta)
            return {"ok": True, "action": "scroll", "delta": delta}

        if action == "text":
            text = str(payload.get("text", ""))
            for ch in text:
                if ch == "\n":
                    self._send_vk(SPECIAL_KEYS["enter"])
                else:
                    self._send_unicode_char(ch)
            return {"ok": True, "action": "text", "length": len(text)}

        if action == "key":
            key_name = str(payload.get("key", "")).lower()
            vk = SPECIAL_KEYS.get(key_name)
            if vk is None:
                return {"ok": False, "error": f"Unsupported key: {key_name}"}
            self._send_vk(vk)
            return {"ok": True, "action": "key", "key": key_name}

        return {"ok": False, "error": f"Unknown input action: {action}"}

    def release_all(self) -> None:
        if self._is_dragging:
            self._mouse_event(MOUSEEVENTF_LEFTUP)
            self._is_dragging = False
