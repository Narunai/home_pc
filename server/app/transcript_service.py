from __future__ import annotations

import json
import os
import re
import sqlite3
from pathlib import Path
from typing import Any
from urllib.parse import unquote

_SAFE_CONV_ID_RE = re.compile(r"^[A-Za-z0-9_-]{8,128}$")
_USER_REQ_RE = re.compile(r"<USER_REQUEST>\s*(.*?)\s*</USER_REQUEST>", re.DOTALL)


def get_antigravity_data_dir() -> Path:
    override = os.getenv("ANTIGRAVITY_DATA_DIR", "").strip()
    if override:
        return Path(override)
    return Path.home() / ".gemini" / "antigravity"


def _extract_workspace_name(workspace_uris_raw: str) -> str | None:
    if not workspace_uris_raw:
        return None
    try:
        uris = json.loads(workspace_uris_raw)
        if not isinstance(uris, list) or not uris:
            return None
        first = unquote(str(uris[0])).rstrip("/\\")
        if not first:
            return None
        # Handle file:///d:/Project_personal/LocalPC -> LocalPC
        parts = re.split(r"[/\\]+", first)
        name = parts[-1].strip() if parts else ""
        return name or None
    except Exception:
        return None


def build_project_name_map(data_dir: Path | None = None) -> dict[str, str]:
    """Read local Antigravity conversation_summaries.db (read-only) to map project_id -> folder name."""
    root = data_dir or get_antigravity_data_dir()
    db_path = root / "conversation_summaries.db"
    mapping: dict[str, str] = {"outside-of-project": "General"}
    if not db_path.exists():
        return mapping

    try:
        con = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True, timeout=2.0)
        try:
            rows = con.execute(
                "SELECT project_id, workspace_uris FROM conversation_summaries "
                "WHERE project_id IS NOT NULL AND project_id != '' AND workspace_uris IS NOT NULL AND workspace_uris != ''"
            ).fetchall()
            for pid, uris_raw in rows:
                pid_str = str(pid)
                if pid_str in mapping:
                    continue
                ws_name = _extract_workspace_name(str(uris_raw))
                if ws_name:
                    mapping[pid_str] = ws_name
        finally:
            con.close()
    except Exception:
        pass
    return mapping


def _clean_user_text(raw: str) -> str:
    match = _USER_REQ_RE.search(raw)
    if match:
        return match.group(1).strip()
    # Strip trailing metadata tags if present without USER_REQUEST wrapper
    cleaned = re.split(r"<ADDITIONAL_METADATA>", raw, maxsplit=1)[0]
    return cleaned.strip()


def _parse_jsonl_transcript(path: Path, limit: int) -> list[dict[str, Any]]:
    messages: list[dict[str, Any]] = []
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            obj = json.loads(line)
        except json.JSONDecodeError:
            continue

        step_type = str(obj.get("type", ""))
        source = str(obj.get("source", ""))
        created_at = str(obj.get("created_at", ""))
        step_index = str(obj.get("step_index", ""))

        if step_type == "USER_INPUT" and source == "USER_EXPLICIT":
            text = _clean_user_text(str(obj.get("content", "")))
            if text:
                messages.append(
                    {
                        "role": "user",
                        "text": text,
                        "created_at": created_at,
                        "step_index": step_index,
                    }
                )
        elif step_type == "PLANNER_RESPONSE":
            content = str(obj.get("content", "")).strip()
            tool_calls = obj.get("tool_calls") or []
            model = str(obj.get("model", ""))
            if content:
                messages.append(
                    {
                        "role": "assistant",
                        "text": content,
                        "created_at": created_at,
                        "model": model,
                        "tool_calls_count": len(tool_calls) if isinstance(tool_calls, list) else 0,
                        "step_index": step_index,
                    }
                )
            elif isinstance(tool_calls, list) and tool_calls:
                names = [
                    str(tc.get("name", "tool"))
                    for tc in tool_calls
                    if isinstance(tc, dict)
                ]
                summary = ", ".join(names[:4])
                if len(names) > 4:
                    summary += f" (+{len(names) - 4})"
                messages.append(
                    {
                        "role": "tool",
                        "text": f"Used tools: {summary}",
                        "created_at": created_at,
                        "tool_calls_count": len(names),
                        "step_index": step_index,
                    }
                )

    if limit > 0 and len(messages) > limit:
        return messages[-limit:]
    return messages


def _fallback_fts_messages(conversation_id: str, data_dir: Path) -> list[dict[str, Any]]:
    db_path = data_dir / "conversation_summaries.db"
    if not db_path.exists():
        return []
    messages: list[dict[str, Any]] = []
    try:
        con = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True, timeout=2.0)
        try:
            rows = con.execute(
                "SELECT user_body, agent_body FROM conversations_fts "
                "WHERE conversation_id = ? ORDER BY chunk_index ASC",
                (conversation_id,),
            ).fetchall()
            for user_body, agent_body in rows:
                u = str(user_body or "").strip()
                a = str(agent_body or "").strip()
                if u:
                    messages.append({"role": "user", "text": u, "created_at": ""})
                if a:
                    messages.append({"role": "assistant", "text": a, "created_at": ""})
        finally:
            con.close()
    except Exception:
        pass
    return messages


def get_conversation_messages(
    conversation_id: str,
    limit: int = 120,
    data_dir: Path | None = None,
) -> list[dict[str, Any]]:
    cid = conversation_id.strip()
    if not _SAFE_CONV_ID_RE.match(cid):
        raise ValueError("Invalid conversation ID format.")

    root = data_dir or get_antigravity_data_dir()
    logs_dir = root / "brain" / cid / ".system_generated" / "logs"
    full_path = logs_dir / "transcript_full.jsonl"
    compact_path = logs_dir / "transcript.jsonl"

    if full_path.exists():
        return _parse_jsonl_transcript(full_path, limit=limit)
    if compact_path.exists():
        return _parse_jsonl_transcript(compact_path, limit=limit)
    return _fallback_fts_messages(cid, root)
