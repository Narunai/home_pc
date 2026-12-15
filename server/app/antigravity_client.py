from __future__ import annotations

from typing import Any

import httpx

from .config import get_settings


class AntigravityBridgeError(RuntimeError):
    pass


class AntigravityClient:
    """Client for the local Antigravity Language Server ConversationService API."""

    def __init__(
        self,
        ls_address: str | None = None,
        csrf_token: str | None = None,
        project_id: str | None = None,
    ) -> None:
        settings = get_settings()
        self.ls_address = (ls_address if ls_address is not None else settings.antigravity_ls_address).strip()
        self.csrf_token = (csrf_token if csrf_token is not None else settings.antigravity_csrf_token).strip()
        self.project_id = (project_id if project_id is not None else settings.antigravity_project_id).strip()

    @property
    def is_configured(self) -> bool:
        return bool(self.ls_address and self.csrf_token)

    def status(self) -> dict[str, Any]:
        return {
            "configured": self.is_configured,
            "ls_address": self.ls_address if self.is_configured else "",
            "project_id": self.project_id,
            "hint": (
                "Connected to local Antigravity Language Server."
                if self.is_configured
                else "Set ANTIGRAVITY_LS_ADDRESS and ANTIGRAVITY_CSRF_TOKEN in server/.env "
                "or launch the server from an Antigravity terminal."
            ),
        }

    async def _post(self, method: str, body: dict[str, Any]) -> dict[str, Any]:
        if not self.is_configured:
            raise AntigravityBridgeError(
                "Antigravity LS is not configured. Set ANTIGRAVITY_LS_ADDRESS and ANTIGRAVITY_CSRF_TOKEN."
            )
        addr = self.ls_address.replace("localhost:", "127.0.0.1:")
        url = f"http://{addr}/product.v1.ConversationService/{method}"
        headers = {
            "Content-Type": "application/json",
            "Connect-Protocol-Version": "1",
            "x-antigravity-csrf-token": self.csrf_token,
        }
        try:
            async with httpx.AsyncClient(timeout=15.0, trust_env=False) as client:
                resp = await client.post(url, headers=headers, json=body)
                if resp.status_code >= 400:
                    raise AntigravityBridgeError(f"Antigravity LS error ({resp.status_code}): {resp.text[:300]}")
                return resp.json()
        except httpx.HTTPError as exc:
            raise AntigravityBridgeError(f"Antigravity LS request failed: {exc}") from exc

    async def list_conversations(self, page_size: int = 20, include_archived: bool = False) -> dict[str, Any]:
        payload: dict[str, Any] = {
            "pageSize": min(max(page_size, 1), 100),
            "includeArchived": include_archived,
        }
        return await self._post("ListConversations", payload)

    async def get_conversation(self, conversation_id: str) -> dict[str, Any]:
        return await self._post("GetConversation", {"conversationId": conversation_id})

    async def create_conversation(
        self,
        prompt: str,
        title: str | None = None,
        model: str = "flash",
        project_id: str | None = None,
    ) -> dict[str, Any]:
        payload: dict[str, Any] = {
            "model": model,
            "tags": ["mobile-remote"],
        }
        effective_project_id = (project_id if project_id is not None else self.project_id).strip()
        if effective_project_id and effective_project_id != "outside-of-project":
            payload["projectId"] = effective_project_id
        if title:
            payload["title"] = title
        if prompt.strip():
            payload["prompt"] = [{"text": prompt.strip()}]
        return await self._post("CreateConversation", payload)

    async def update_conversation(
        self,
        conversation_id: str,
        annotations: dict[str, Any],
    ) -> dict[str, Any]:
        return await self._post(
            "UpdateConversation",
            {"conversationId": conversation_id, "annotations": annotations},
        )
