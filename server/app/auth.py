from __future__ import annotations

import hmac
from fastapi import Header, HTTPException, status

from .config import get_settings


def verify_token_value(token: str | None) -> bool:
    expected = get_settings().api_token
    if not token or not expected:
        return False
    return hmac.compare_digest(token.strip(), expected.strip())


def require_bearer_token(authorization: str | None = Header(default=None)) -> str:
    if not authorization or not authorization.lower().startswith("bearer "):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Missing or invalid Authorization header",
        )
    token = authorization[7:].strip()
    if not verify_token_value(token):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid API token",
        )
    return token
