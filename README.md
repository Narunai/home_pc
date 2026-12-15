# Home PC Bridge & Android Remote (MVP)

เชื่อมต่อ **มือถือ Android** เข้ากับ **คอมพิวเตอร์ Windows ที่บ้าน** ผ่านเครือข่ายส่วนตัว **ZeroTier** (ฟรี ไม่ต้องเช่า VPS ไม่ต้องเปิดพอร์ตเร้าเตอร์) เพื่อ:
1. **Remote Touch Screen (Tap & Drag):** สตรีมหน้าจอคอมลงมือถือ พร้อมระบบ **แตะและลากตรงจุด** ออกแบบมาสำหรับเล่นเกมผ่าน **Android Emulator** (BlueStacks, LDPlayer, MuMu, Nox, AVD)
2. **Antigravity Mobile Bridge:** เชื่อมต่อกับ **Antigravity** ในเครื่องเพื่อดูรายการแชท, เช็กสถานะรัน และส่ง Prompt สั่งงานจากมือถือ
3. **PC Telemetry & Quick Launch:** ดูสถานะ CPU / RAM / Disk / ZeroTier IP และกดเปิดแอปหรืออีมูเลเตอร์จากมือถือ

ดูเอกสารออกแบบระบบเต็มที่ [docs/design.md](docs/design.md)

---

## โครงสร้างโปรเจ็ค

```text
home_pc/
├── docs/
│   └── design.md            # สถาปัตยกรรมและแผนระบบ
├── server/                  # Python FastAPI Bridge Server (รันบน Windows PC)
│   ├── app/
│   │   ├── main.py          # REST API + WebSocket Screen Stream & Touch Input
│   │   ├── input_controller.py  # แปลง Tap & Drag จากมือถือเป็น Win32 Mouse/Key
│   │   ├── screen_stream.py # จับภาพหน้าจอด้วย mss + JPEG Stream
│   │   ├── antigravity_client.py # เชื่อมต่อ Antigravity ConversationService
│   │   └── system_service.py # สถานะเครื่อง + ZeroTier IP + เปิดแอปตาม Allowlist
│   ├── tests/               # pytest test suite
│   ├── config.json          # รายชื่อแอปที่อนุญาตให้เปิดจากมือถือ
│   ├── .env.example         # ตัวอย่างค่าตั้งค่า (API_TOKEN, Antigravity env)
│   └── start_server.ps1     # สคริปต์รันเซิร์ฟเวอร์บน Windows
└── mobile/                  # แอป Android (Flutter)
    └── lib/
        ├── main.dart
        ├── models/connection_config.dart
        ├── services/bridge_api.dart
        └── screens/
            ├── remote_screen_tab.dart  # หน้าจอแตะ-ลากสำหรับเกมอีมู
            ├── antigravity_tab.dart    # หน้าจอเชื่อม Antigravity
            ├── pc_dashboard_tab.dart   # สถานะคอม & เปิดแอป
            └── settings_screen.dart    # ตั้งค่า ZeroTier IP & Token
```

---

## วิธีเริ่มต้นใช้งาน (Step-by-Step)

### 1. ตั้งค่า ZeroTier (ฟรี)
1. สมัครบัญชีที่ [my.zerotier.com](https://my.zerotier.com) แล้วสร้าง Network ใหม่ (เลือก **Private**)
2. ติดตั้ง **ZeroTier One** บน **Windows PC** และแอป **ZeroTier One** บน **มือถือ Android**
3. Join Network ID เดียวกันทั้ง 2 เครื่อง แล้วเข้าไปกดติ๊ก **Auth** ในหน้าเว็บ ZeroTier
4. จดเลข **Managed IP** ของเครื่อง Windows PC (เช่น `10.147.20.10`)

### 2. รัน PC Bridge Server (บน Windows)
```powershell
cd server
Copy-Item .env.example .env
# แก้ไข server\.env เพื่อตั้ง API_TOKEN ของคุณเอง
# (ถ้าต้องการเชื่อม Antigravity ให้รัน start_server.ps1 จาก Terminal ใน Antigravity หรือใส่ ANTIGRAVITY_LS_ADDRESS / ANTIGRAVITY_CSRF_TOKEN ใน .env)
.\start_server.ps1
```
*(แก้ไข path ของ Android Emulator ใน `server/config.json` ให้ตรงกับเครื่องของคุณ)*

### 3. Build แอป Android (Flutter)
```powershell
cd mobile
flutter pub get
flutter build apk --release
```
ไฟล์ `.apk` จะอยู่ที่ `mobile/build/app/outputs/flutter-apk/app-release.apk` นำไปติดตั้งบนมือถือ Android ได้เลย

### 4. เชื่อมต่อจากมือถือ
1. เปิดแอป **ZeroTier One** บนมือถือแล้วกดเชื่อมต่อ Network
2. เปิดแอป **Home PC Remote** → กดไอคอนฟันเฟือง (Settings)
3. กรอก **PC ZeroTier IP**, Port `8787`, และ **API Token** ให้ตรงกับ `server/.env` → กด **Test** → **Save**
4. ใช้งานได้ทั้งแท็บ **Remote** (แตะ-ลากเล่นเกมอีมู), **Antigravity**, และ **PC & Apps**
