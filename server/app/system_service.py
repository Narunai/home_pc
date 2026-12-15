from __future__ import annotations

import platform
import socket
import subprocess
import time
from typing import Any

import psutil

from .config import AppEntry, load_allowed_apps


def detect_zerotier_ips() -> list[str]:
    """Detect IPv4 addresses bound to ZeroTier virtual network adapters."""
    found: list[str] = []
    try:
        for iface_name, addrs in psutil.net_if_addrs().items():
            lower_name = iface_name.lower()
            is_zt = "zerotier" in lower_name or lower_name.startswith("zt")
            for addr in addrs:
                if addr.family == socket.AF_INET and addr.address and not addr.address.startswith("127."):
                    if is_zt:
                        found.append(addr.address)
    except Exception:
        pass
    return found


def get_system_status() -> dict[str, Any]:
    mem = psutil.virtual_memory()
    disk = psutil.disk_usage("/")
    uptime_seconds = int(time.time() - psutil.boot_time())
    return {
        "hostname": socket.gethostname(),
        "os": f"{platform.system()} {platform.release()}",
        "cpu_percent": psutil.cpu_percent(interval=0.1),
        "ram_percent": mem.percent,
        "ram_used_gb": round(mem.used / (1024**3), 2),
        "ram_total_gb": round(mem.total / (1024**3), 2),
        "disk_percent": disk.percent,
        "disk_free_gb": round(disk.free / (1024**3), 2),
        "uptime_seconds": uptime_seconds,
        "zerotier_ips": detect_zerotier_ips(),
    }


def list_apps() -> list[dict[str, Any]]:
    return [
        {"id": a.id, "name": a.name, "icon": a.icon, "command": a.command}
        for a in load_allowed_apps()
    ]


def launch_allowed_app(app_id: str) -> dict[str, Any]:
    apps: list[AppEntry] = load_allowed_apps()
    match = next((a for a in apps if a.id == app_id), None)
    if match is None:
        raise KeyError(f"App '{app_id}' is not in the allowlist.")

    proc = subprocess.Popen(
        [match.command, *match.args],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    return {"launched": True, "id": match.id, "name": match.name, "pid": proc.pid}
