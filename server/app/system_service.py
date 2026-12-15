from __future__ import annotations

import json
import platform
import re
import socket
import subprocess
import time
from pathlib import Path
from typing import Any

import psutil

from .config import AppEntry, SERVER_ROOT, get_settings, load_allowed_apps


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


def _save_apps_list(apps: list[AppEntry]) -> None:
    target = SERVER_ROOT / "config.local.json"
    data = {
        "apps": [
            {"id": a.id, "name": a.name, "command": a.command, "args": a.args, "icon": a.icon}
            for a in apps
        ]
    }
    target.write_text(json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8")


def add_allowed_app(name: str, command: str, icon: str = "apps") -> dict[str, Any]:
    clean_name = name.strip()
    clean_cmd = command.strip().strip('"')
    if not clean_name or not clean_cmd:
        raise ValueError("App name and command path are required.")
    slug = re.sub(r"[^a-z0-9]+", "_", clean_name.lower()).strip("_") or f"app_{int(time.time())}"
    apps = load_allowed_apps()
    existing_ids = {a.id for a in apps}
    app_id = slug
    suffix = 2
    while app_id in existing_ids:
        app_id = f"{slug}_{suffix}"
        suffix += 1
    entry = AppEntry(id=app_id, name=clean_name, command=clean_cmd, args=[], icon=icon)
    apps.append(entry)
    _save_apps_list(apps)
    return {"id": entry.id, "name": entry.name, "command": entry.command, "icon": entry.icon}


def remove_allowed_app(app_id: str) -> bool:
    apps = load_allowed_apps()
    new_apps = [a for a in apps if a.id != app_id]
    if len(new_apps) == len(apps):
        return False
    _save_apps_list(new_apps)
    return True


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


_SAFE_PROJECT_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._ -]{0,63}$")


def list_projects(query: str = "") -> list[dict[str, Any]]:
    root = get_settings().projects_root
    if not root.exists() or not root.is_dir():
        return []
    q = query.strip().lower()
    items: list[dict[str, Any]] = []
    for entry in root.iterdir():
        if not entry.is_dir() or entry.name.startswith("."):
            continue
        if q and q not in entry.name.lower():
            continue
        try:
            mtime = int(entry.stat().st_mtime)
        except OSError:
            mtime = 0
        items.append(
            {
                "name": entry.name,
                "path": str(entry),
                "has_git": (entry / ".git").exists(),
                "updated_ts": mtime,
            }
        )
    items.sort(key=lambda x: x["updated_ts"], reverse=True)
    return items


def create_project(name: str, init_git: bool = True) -> dict[str, Any]:
    clean = name.strip()
    if not _SAFE_PROJECT_RE.match(clean):
        raise ValueError(
            "Invalid project name. Use letters, numbers, spaces, '-', '_', or '.' (1-64 chars)."
        )
    root = get_settings().projects_root
    root.mkdir(parents=True, exist_ok=True)
    target = (root / clean).resolve()
    if target.parent != root.resolve():
        raise ValueError("Invalid project path.")
    if target.exists():
        raise FileExistsError(f"Project '{clean}' already exists.")
    target.mkdir(parents=False, exist_ok=False)
    (target / "README.md").write_text(f"# {clean}\n", encoding="utf-8")
    git_ok = False
    if init_git:
        try:
            res = subprocess.run(
                ["git", "init", "-b", "main"],
                cwd=str(target),
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                check=False,
            )
            git_ok = res.returncode == 0
        except OSError:
            git_ok = False
    return {
        "created": True,
        "name": clean,
        "path": str(target),
        "has_git": git_ok,
    }
