from __future__ import annotations

import json
import os
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from dotenv import load_dotenv

SERVER_ROOT = Path(__file__).resolve().parent.parent
load_dotenv(SERVER_ROOT / ".env")


@dataclass
class AppEntry:
    id: str
    name: str
    command: str
    args: list[str] = field(default_factory=list)
    icon: str = "apps"


@dataclass
class Settings:
    api_token: str
    host: str
    port: int
    stream_monitor: int
    antigravity_ls_address: str
    antigravity_csrf_token: str
    antigravity_project_id: str
    projects_root: Path
    stun_url: str
    turn_url: str
    turn_username: str
    turn_password: str
    aws_host: str
    frp_port: int
    frp_token: str
    config_path: Path


def get_settings() -> Settings:
    local_cfg = SERVER_ROOT / "config.local.json"
    default_cfg = SERVER_ROOT / "config.json"
    cfg_path = local_cfg if local_cfg.exists() else default_cfg
    default_projects_root = SERVER_ROOT.parent.parent
    raw_projects_root = os.getenv("PROJECTS_ROOT", "").strip()
    projects_root = Path(raw_projects_root) if raw_projects_root else default_projects_root
    return Settings(
        api_token=os.getenv("API_TOKEN", "change-me-to-a-strong-token"),
        host=os.getenv("HOST", "0.0.0.0"),
        port=int(os.getenv("PORT", "8787")),
        stream_monitor=int(os.getenv("STREAM_MONITOR", "1")),
        antigravity_ls_address=os.getenv("ANTIGRAVITY_LS_ADDRESS", "").strip(),
        antigravity_csrf_token=os.getenv("ANTIGRAVITY_CSRF_TOKEN", "").strip(),
        antigravity_project_id=os.getenv("ANTIGRAVITY_PROJECT_ID", "").strip(),
        projects_root=projects_root,
        stun_url=os.getenv("STUN_URL", "stun:stun.l.google.com:19302").strip(),
        turn_url=os.getenv("TURN_URL", "").strip(),
        turn_username=os.getenv("TURN_USERNAME", "").strip(),
        turn_password=os.getenv("TURN_PASSWORD", "").strip(),
        aws_host=os.getenv("AWS_HOST", "").strip(),
        frp_port=int(os.getenv("FRP_PORT", "7000")),
        frp_token=os.getenv("FRP_TOKEN", "").strip(),
        config_path=cfg_path,
    )


def load_allowed_apps(config_path: Path | None = None) -> list[AppEntry]:
    path = config_path or get_settings().config_path
    if not path.exists():
        return []
    raw: dict[str, Any] = json.loads(path.read_text(encoding="utf-8"))
    apps: list[AppEntry] = []
    for item in raw.get("apps", []):
        apps.append(
            AppEntry(
                id=str(item["id"]),
                name=str(item["name"]),
                command=str(item["command"]),
                args=[str(a) for a in item.get("args", [])],
                icon=str(item.get("icon", "apps")),
            )
        )
    return apps
