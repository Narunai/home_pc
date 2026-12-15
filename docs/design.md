# Home PC Bridge & Mobile Remote MVP — Design Document

## 1. Overview & Goals
This project connects an **Android phone** to a **Windows Host PC** over a private **ZeroTier** virtual LAN without requiring a paid VPS, public static IP, or router port forwarding.

### Core MVP Capabilities
1. **Direct Touch Remote Screen (Tap & Drag for Android Emulators):**
   - Stream the PC screen (or a target monitor/window) over WebSocket to the Flutter Android app.
   - Map mobile touch gestures (`pointer_down`, `pointer_move`, `pointer_up`) directly to Windows pointer input (`SetCursorPos` + `mouse_event`) so Android emulators (BlueStacks, LDPlayer, MuMu, Nox, AVD) respond naturally to **tap and drag** like native mobile games.
   - Support quick keyboard text injection, back/right-click, and adjustable FPS/JPEG quality for mobile data or Wi-Fi.
2. **Antigravity Mobile Bridge:**
   - Bridge the local Antigravity Language Server (`ConversationService` HTTP+JSON API) over ZeroTier with Bearer Token authentication.
   - Allow the Android app to list conversations, check run states (`IDLE` / `RUNNING`), and create a new conversation with an initial prompt.
3. **PC Telemetry & Quick App Launcher:**
   - Display real-time CPU, RAM, Disk usage, uptime, and detected ZeroTier IP.
   - Launch pre-approved local applications (e.g., Android Emulator, Antigravity, Chrome) from an allowlist config.

## 2. System Architecture

```text
+-----------------------------------+
|  Android Phone (Flutter App)      |
|  - Remote Touch Screen (Tap/Drag) |
|  - Antigravity Conversations UI   |
|  - PC Status & App Launcher       |
+-----------------+-----------------+
                  |  HTTP + WebSocket (Bearer Token)
                  |  via ZeroTier Virtual LAN (e.g. 10.147.x.x:8787)
                  v
+-----------------------------------+
|  Windows Host PC (FastAPI Server) |
|  - Auth Middleware (API Token)    |
|  - Screen Capture (mss + Pillow)  |
|  - Input Injector (Win32 ctypes)  |
|  - Antigravity LS Client          |
|  - System Telemetry (psutil)      |
+-----------------------------------+
         |                 |
         v                 v
 [Android Emulator]  [Antigravity LS]
 (Tap/Drag Games)    (ConversationService)
```

## 3. Security Model
- **Network Layer:** ZeroTier Private Network (requires explicit device authorization on `my.zerotier.com`). No public ports exposed on the router.
- **Application Layer:** Every REST endpoint requires `Authorization: Bearer <API_TOKEN>` and every WebSocket requires `?token=<API_TOKEN>`.
- **App Launcher Safety:** Only apps explicitly listed in `server/config.json` can be launched by ID; arbitrary shell execution from the mobile client is not exposed in the MVP.

## 4. Touch Coordinate Mapping (Tap & Drag)
- The Flutter app displays the streamed frame inside an `AspectRatio` / `BoxFit.contain` viewport and computes normalized coordinates `(nx, ny)` in `[0.0, 1.0]` relative to the actual rendered image bounds (ignoring letterbox bars).
- On the PC, `(nx, ny)` maps to:
  - `abs_x = monitor.left + int(nx * monitor.width)`
  - `abs_y = monitor.top + int(ny * monitor.height)`
- Events:
  - `down`: move cursor to `(abs_x, abs_y)` + `MOUSEEVENTF_LEFTDOWN`
  - `move`: move cursor to `(abs_x, abs_y)` while button is held (smooth drag!)
  - `up`: move cursor to `(abs_x, abs_y)` + `MOUSEEVENTF_LEFTUP`
  - `right_click`: right-click at `(abs_x, abs_y)` (useful as Back / context menu)
  - `text`: type UTF-8/ASCII text or special keys (`enter`, `backspace`, `escape`)

## 5. Future Roadmap (Post-MVP)
- H.264 / WebRTC hardware-encoded streaming (NVENC via Apollo/Sunshine or Pion/aiortc) for 60 FPS low-latency upgrades.
- Multi-touch / pinch-to-zoom forwarding via ADB directly to the emulator (`scrcpy` protocol).
- Wake-on-LAN / Smart Plug integration button inside the Flutter app.
