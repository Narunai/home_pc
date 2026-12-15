from __future__ import annotations

import os
from fastapi.testclient import TestClient

os.environ["API_TOKEN"] = "test-secret-token"

from app.input_controller import InputController, MonitorRect, map_normalized_point
from app.main import app

client = TestClient(app)
AUTH_HEADERS = {"Authorization": "Bearer test-secret-token"}


def test_health_endpoint() -> None:
    res = client.get("/health")
    assert res.status_code == 200
    assert res.json()["status"] == "ok"


def test_auth_required_for_protected_routes() -> None:
    assert client.get("/api/system/status").status_code == 401
    assert client.get("/api/system/status", headers={"Authorization": "Bearer wrong"}).status_code == 401


def test_system_status_and_apps() -> None:
    res = client.get("/api/system/status", headers=AUTH_HEADERS)
    assert res.status_code == 200
    body = res.json()
    assert "cpu_percent" in body
    assert "ram_percent" in body
    assert "zerotier_ips" in body

    apps_res = client.get("/api/system/apps", headers=AUTH_HEADERS)
    assert apps_res.status_code == 200
    assert isinstance(apps_res.json()["apps"], list)


def test_antigravity_status() -> None:
    res = client.get("/api/antigravity/status", headers=AUTH_HEADERS)
    assert res.status_code == 200
    assert "configured" in res.json()


def test_coordinate_mapping_clamps_bounds() -> None:
    rect = MonitorRect(left=0, top=0, width=1920, height=1080)
    assert map_normalized_point(0.0, 0.0, rect) == (0, 0)
    assert map_normalized_point(1.0, 1.0, rect) == (1919, 1079)
    assert map_normalized_point(-0.5, 1.5, rect) == (0, 1079)


def test_input_controller_tap_and_drag_sequence() -> None:
    ctrl = InputController(dry_run=True)
    rect = MonitorRect(left=0, top=0, width=1000, height=1000)

    r1 = ctrl.handle_event({"type": "down", "x": 0.2, "y": 0.3}, rect)
    r2 = ctrl.handle_event({"type": "move", "x": 0.5, "y": 0.6}, rect)
    r3 = ctrl.handle_event({"type": "up", "x": 0.5, "y": 0.6}, rect)

    assert r1["ok"] and r1["action"] == "down"
    assert r2["ok"] and r2["action"] == "move"
    assert r3["ok"] and r3["action"] == "up"


def test_projects_list_and_create(tmp_path) -> None:
    os.environ["PROJECTS_ROOT"] = str(tmp_path)
    (tmp_path / "AlphaApp").mkdir()
    (tmp_path / "BetaGame").mkdir()

    res = client.get("/api/projects", headers=AUTH_HEADERS)
    assert res.status_code == 200
    names = [p["name"] for p in res.json()["projects"]]
    assert "AlphaApp" in names and "BetaGame" in names

    filtered = client.get("/api/projects?q=beta", headers=AUTH_HEADERS)
    assert filtered.status_code == 200
    assert [p["name"] for p in filtered.json()["projects"]] == ["BetaGame"]

    created = client.post(
        "/api/projects",
        headers=AUTH_HEADERS,
        json={"name": "NewMobileProj", "init_git": False},
    )
    assert created.status_code == 200
    assert created.json()["project"]["name"] == "NewMobileProj"
    assert (tmp_path / "NewMobileProj" / "README.md").exists()


def test_transcript_parser_extracts_user_assistant_and_tools(tmp_path) -> None:
    import json
    from app.transcript_service import get_conversation_messages

    cid = "11111111-2222-3333-4444-555555555555"
    logs_dir = tmp_path / "brain" / cid / ".system_generated" / "logs"
    logs_dir.mkdir(parents=True)
    lines = [
        json.dumps(
            {
                "step_index": "0",
                "source": "USER_EXPLICIT",
                "type": "USER_INPUT",
                "created_at": "2026-12-15T03:08:05Z",
                "content": "<USER_REQUEST>\nสวัสดี\n</USER_REQUEST>\n<ADDITIONAL_METADATA>x</ADDITIONAL_METADATA>",
            }
        ),
        json.dumps(
            {
                "step_index": "1",
                "source": "MODEL",
                "type": "PLANNER_RESPONSE",
                "created_at": "2026-12-15T03:08:08Z",
                "tool_calls": [{"name": "read_file"}],
            }
        ),
        json.dumps(
            {
                "step_index": "2",
                "source": "MODEL",
                "type": "PLANNER_RESPONSE",
                "created_at": "2026-12-15T03:08:10Z",
                "model": "gemini-4-neon-high",
                "content": "สวัสดีครับ มีอะไรให้ช่วยไหม",
            }
        ),
    ]
    (logs_dir / "transcript.jsonl").write_text("\n".join(lines), encoding="utf-8")

    msgs = get_conversation_messages(cid, data_dir=tmp_path)
    assert len(msgs) == 3
    assert msgs[0]["role"] == "user" and msgs[0]["text"] == "สวัสดี"
    assert msgs[1]["role"] == "tool" and "read_file" in msgs[1]["text"]
    assert msgs[2]["role"] == "assistant" and "สวัสดีครับ" in msgs[2]["text"]


def test_windows_sendinput_struct_size() -> None:
    import ctypes
    import sys
    from app import input_controller

    if sys.platform == "win32":
        expected = 40 if ctypes.sizeof(ctypes.c_void_p) == 8 else 28
        assert ctypes.sizeof(input_controller._INPUT) == expected


def test_pc_app_ui_and_phone_mirror_status() -> None:
    page = client.get("/")
    assert page.status_code == 200
    assert "Home PC Studio" in page.text

    st = client.get("/api/phone-mirror/status", headers=AUTH_HEADERS)
    assert st.status_code == 200
    assert st.json()["sharing"] is False


def test_webrtc_config_endpoint() -> None:
    res = client.get("/api/webrtc/config", headers=AUTH_HEADERS)
    assert res.status_code == 200
    body = res.json()
    assert "available" in body
    assert "ice_servers" in body
    assert body["preferred_codec"] == "H264"


def test_python_reverse_tunnel_end_to_end() -> None:
    import asyncio
    import importlib.util
    from pathlib import Path
    from app.tunnel_client import run_tunnel_session

    tunnel_srv_path = Path(__file__).resolve().parents[2] / "deploy" / "aws-bangkok" / "tunnel_server.py"
    spec = importlib.util.spec_from_file_location("tunnel_server", tunnel_srv_path)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)

    async def run() -> None:
        async def echo_handler(r: asyncio.StreamReader, w: asyncio.StreamWriter) -> None:
            data = await r.readexactly(5)
            w.write(b"ACK:" + data)
            await w.drain()
            w.close()

        echo_srv = await asyncio.start_server(echo_handler, "127.0.0.1", 0)
        echo_port = echo_srv.sockets[0].getsockname()[1]

        tunnel_srv = mod.ReverseTunnelServer(control_port=0, public_port=0, token="sec-tok")
        ctrl_port, pub_port = await tunnel_srv.start()

        stop_evt = asyncio.Event()
        client_task = asyncio.create_task(
            run_tunnel_session("127.0.0.1", ctrl_port, echo_port, "sec-tok", stop_event=stop_evt)
        )
        await asyncio.sleep(0.15)

        try:
            pub_r, pub_w = await asyncio.open_connection("127.0.0.1", pub_port)
            pub_w.write(b"HELLO")
            await pub_w.drain()
            reply = await asyncio.wait_for(pub_r.readexactly(9), timeout=3.0)
            assert reply == b"ACK:HELLO"
            pub_w.close()
        finally:
            stop_evt.set()
            client_task.cancel()
            try:
                await client_task
            except BaseException:
                pass
            await tunnel_srv.close()
            echo_srv.close()
            await echo_srv.wait_closed()

    asyncio.run(run())


def test_input_controller_double_click() -> None:
    controller = InputController(dry_run=True)
    rect = MonitorRect(left=0, top=0, width=1920, height=1080)
    res = controller.handle_event({"type": "double_click", "x": 0.5, "y": 0.5}, rect)
    assert res["ok"] is True
    assert res["action"] == "double_click"
    assert res["x"] == 960
    assert res["y"] == 540

