from __future__ import annotations

import asyncio
import socket

from .config import get_settings


def _enable_nodelay(writer: asyncio.StreamWriter) -> None:
    sock = writer.get_extra_info("socket")
    if sock is not None:
        try:
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        except OSError:
            pass


async def _pipe(reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
    try:
        while True:
            chunk = await reader.read(65536)
            if not chunk:
                break
            writer.write(chunk)
            await writer.drain()
    except Exception:
        pass
    finally:
        try:
            if writer.can_write_eof():
                writer.write_eof()
        except Exception:
            pass
        try:
            writer.close()
        except Exception:
            pass


async def _handle_open_channel(
    aws_host: str,
    control_port: int,
    local_port: int,
    token: str,
    conn_id: str,
) -> None:
    local_writer: asyncio.StreamWriter | None = None
    data_writer: asyncio.StreamWriter | None = None
    try:
        local_reader, local_writer = await asyncio.open_connection("127.0.0.1", local_port)
        data_reader, data_writer = await asyncio.open_connection(aws_host, control_port)
        _enable_nodelay(local_writer)
        _enable_nodelay(data_writer)

        data_writer.write(f"DATA {token} {conn_id}\n".encode("utf-8"))
        await data_writer.drain()

        await asyncio.gather(
            _pipe(local_reader, data_writer),
            _pipe(data_reader, local_writer),
        )
    except Exception:
        pass
    finally:
        if local_writer is not None:
            try:
                local_writer.close()
            except Exception:
                pass
        if data_writer is not None:
            try:
                data_writer.close()
            except Exception:
                pass


async def run_tunnel_session(
    aws_host: str,
    control_port: int,
    local_port: int,
    token: str,
    stop_event: asyncio.Event | None = None,
) -> None:
    ctrl_reader, ctrl_writer = await asyncio.wait_for(
        asyncio.open_connection(aws_host, control_port), timeout=10.0
    )
    _enable_nodelay(ctrl_writer)
    tasks: set[asyncio.Task[None]] = set()

    try:
        ctrl_writer.write(f"CTRL {token}\n".encode("utf-8"))
        await ctrl_writer.drain()
        ack = await asyncio.wait_for(ctrl_reader.readline(), timeout=10.0)
        if ack.decode("utf-8", "replace").strip() != "OK":
            raise RuntimeError(f"Tunnel auth rejected: {ack!r}")

        print(
            f"[tunnel] Connected to {aws_host}:{control_port} -> forwarding 127.0.0.1:{local_port}",
            flush=True,
        )

        while stop_event is None or not stop_event.is_set():
            try:
                line = await asyncio.wait_for(ctrl_reader.readline(), timeout=25.0)
            except asyncio.TimeoutError:
                ctrl_writer.write(b"PONG\n")
                await ctrl_writer.drain()
                continue

            if not line:
                break

            parts = line.decode("utf-8", "replace").strip().split()
            if not parts:
                continue
            cmd = parts[0].upper()
            if cmd == "PING":
                ctrl_writer.write(b"PONG\n")
                await ctrl_writer.drain()
            elif cmd == "OPEN" and len(parts) >= 2:
                conn_id = parts[1]
                t = asyncio.create_task(
                    _handle_open_channel(aws_host, control_port, local_port, token, conn_id)
                )
                tasks.add(t)
                t.add_done_callback(tasks.discard)
    finally:
        for t in list(tasks):
            t.cancel()
        try:
            ctrl_writer.close()
        except Exception:
            pass


async def run_tunnel_forever() -> None:
    settings = get_settings()
    if not settings.aws_host:
        raise RuntimeError("AWS_HOST is not set in server/.env")
    token = settings.frp_token or "homepc-frp-2026"

    while True:
        try:
            await run_tunnel_session(
                aws_host=settings.aws_host,
                control_port=settings.frp_port,
                local_port=settings.port,
                token=token,
            )
        except Exception as exc:
            print(f"[tunnel] Disconnected ({exc}); reconnecting in 2s...", flush=True)
        await asyncio.sleep(2.0)


if __name__ == "__main__":
    try:
        asyncio.run(run_tunnel_forever())
    except KeyboardInterrupt:
        pass
