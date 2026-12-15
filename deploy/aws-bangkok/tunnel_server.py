#!/usr/bin/env python3
"""Pure-Python asyncio Reverse TCP Tunnel Server for Home PC Gateway (AWS EC2)."""

from __future__ import annotations

import argparse
import asyncio
import hmac
import socket
import uuid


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


class ReverseTunnelServer:
    def __init__(self, control_port: int, public_port: int, token: str) -> None:
        self.control_port = control_port
        self.public_port = public_port
        self.token = token
        self._control_writer: asyncio.StreamWriter | None = None
        self._pending: dict[
            str, asyncio.Future[tuple[asyncio.StreamReader, asyncio.StreamWriter, asyncio.Event]]
        ] = {}
        self._ctrl_server: asyncio.AbstractServer | None = None
        self._pub_server: asyncio.AbstractServer | None = None

    async def start(self) -> tuple[int, int]:
        self._ctrl_server = await asyncio.start_server(
            self._handle_control_or_data, "0.0.0.0", self.control_port
        )
        self._pub_server = await asyncio.start_server(
            self._handle_public_client, "0.0.0.0", self.public_port
        )
        ctrl_port = self._ctrl_server.sockets[0].getsockname()[1]
        pub_port = self._pub_server.sockets[0].getsockname()[1]
        return ctrl_port, pub_port

    async def close(self) -> None:
        if self._ctrl_server is not None:
            self._ctrl_server.close()
            await self._ctrl_server.wait_closed()
        if self._pub_server is not None:
            self._pub_server.close()
            await self._pub_server.wait_closed()
        if self._control_writer is not None:
            self._control_writer.close()
            self._control_writer = None

    async def serve_forever(self) -> None:
        await self.start()
        assert self._ctrl_server is not None and self._pub_server is not None
        await asyncio.gather(
            self._ctrl_server.serve_forever(),
            self._pub_server.serve_forever(),
        )

    async def _handle_control_or_data(
        self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter
    ) -> None:
        _enable_nodelay(writer)
        try:
            raw_line = await asyncio.wait_for(reader.readline(), timeout=10.0)
            parts = raw_line.decode("utf-8", "replace").strip().split()
            if len(parts) < 2 or not hmac.compare_digest(parts[1], self.token):
                writer.close()
                return

            cmd = parts[0].upper()
            if cmd == "CTRL":
                old = self._control_writer
                self._control_writer = writer
                if old is not None and old is not writer:
                    try:
                        old.close()
                    except Exception:
                        pass
                writer.write(b"OK\n")
                await writer.drain()
                try:
                    while True:
                        try:
                            line = await asyncio.wait_for(reader.readline(), timeout=15.0)
                        except asyncio.TimeoutError:
                            writer.write(b"PING\n")
                            await writer.drain()
                            continue
                        if not line:
                            break
                finally:
                    if self._control_writer is writer:
                        self._control_writer = None
                    writer.close()
                return

            if cmd == "DATA" and len(parts) >= 3:
                conn_id = parts[2]
                fut = self._pending.pop(conn_id, None)
                if fut is None or fut.done():
                    writer.close()
                    return
                done_evt = asyncio.Event()
                fut.set_result((reader, writer, done_evt))
                await done_evt.wait()
                return

            writer.close()
        except Exception:
            try:
                writer.close()
            except Exception:
                pass

    async def _handle_public_client(
        self, pub_reader: asyncio.StreamReader, pub_writer: asyncio.StreamWriter
    ) -> None:
        _enable_nodelay(pub_writer)
        ctrl = self._control_writer
        if ctrl is None or ctrl.is_closing():
            pub_writer.close()
            return

        conn_id = uuid.uuid4().hex[:16]
        loop = asyncio.get_running_loop()
        fut: asyncio.Future[tuple[asyncio.StreamReader, asyncio.StreamWriter, asyncio.Event]] = (
            loop.create_future()
        )
        self._pending[conn_id] = fut
        done_evt: asyncio.Event | None = None
        data_writer: asyncio.StreamWriter | None = None

        try:
            ctrl.write(f"OPEN {conn_id}\n".encode("utf-8"))
            await ctrl.drain()
            data_reader, data_writer, done_evt = await asyncio.wait_for(fut, timeout=5.0)
            await asyncio.gather(
                _pipe(pub_reader, data_writer),
                _pipe(data_reader, pub_writer),
            )
        except Exception:
            self._pending.pop(conn_id, None)
        finally:
            if done_evt is not None:
                done_evt.set()
            if data_writer is not None:
                try:
                    data_writer.close()
                except Exception:
                    pass
            try:
                pub_writer.close()
            except Exception:
                pass


def main() -> None:
    parser = argparse.ArgumentParser(description="Home PC Reverse Tunnel Server")
    parser.add_argument("--control-port", type=int, default=7000)
    parser.add_argument("--public-port", type=int, default=8787)
    parser.add_argument("--token", required=True)
    args = parser.parse_args()

    server = ReverseTunnelServer(
        control_port=args.control_port,
        public_port=args.public_port,
        token=args.token,
    )
    print(
        f"homepc-tunnel listening control=0.0.0.0:{args.control_port} public=0.0.0.0:{args.public_port}",
        flush=True,
    )
    try:
        asyncio.run(server.serve_forever())
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
