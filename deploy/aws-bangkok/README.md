# AWS EC2 Bangkok (`ap-southeast-7`) WebRTC TURN Relay Guide

ใช้เครื่อง EC2 ขนาดเล็กสุดใน **AWS Region กรุงเทพฯ (`ap-southeast-7`)** เป็น **STUN / TURN Server (`coturn`)** เพื่อให้ WebRTC (H.264/UDP) ทะลุซิม 4G/5G และเน็ตบ้าน CGNAT ได้ด้วยปิงต่ำสุด (~15–25ms แทนที่จะอ้อม ZeroTier ต่างประเทศ 350ms!)

## 1. สร้าง EC2 Instance บน AWS Console
1. เลือก Region มุมขวาบนเป็น **Asia Pacific (Thailand) `ap-southeast-7`**
2. กด **Launch Instance**:
   * **OS:** Ubuntu Server 24.04 LTS (ARM64 หรือ x86_64)
   * **Instance type:** `t4g.nano` (~$3/เดือน) หรือ `t3.micro`
   * **Network / Security Group (Inbound Rules):** เปิดพอร์ตดังนี้:
     * `22 / TCP` (SSH เฉพาะ IP คุณ)
     * `3478 / UDP` (STUN/TURN) — Source `0.0.0.0/0`
     * `3478 / TCP` (TURN fallback) — Source `0.0.0.0/0`
     * `49152 - 65535 / UDP` (WebRTC Media Relay) — Source `0.0.0.0/0`

## 2. รันสคริปต์ติดตั้ง `coturn` ใน 1 คำสั่ง
SSH เข้าไปที่ EC2 แล้วรัน:
```bash
curl -sSL https://raw.githubusercontent.com/Narunai/home_pc/main/deploy/aws-bangkok/setup_turn_ec2.sh -o setup_turn_ec2.sh
sudo bash setup_turn_ec2.sh homepc YourStrongPassword123
```

## 3. นำค่าที่ได้มาใส่ในคอมที่บ้าน (`server/.env`)
คัดลอก 4 บรรทัดที่สคริปต์พิมพ์ออกมาไปวางท้ายไฟล์ `server/.env`:
```env
STUN_URL=stun:<AWS_PUBLIC_IP>:3478
TURN_URL=turn:<AWS_PUBLIC_IP>:3478
TURN_USERNAME=homepc
TURN_PASSWORD=YourStrongPassword123
```
จากนั้นรีสตาร์ท `HomePC_App.bat` บนคอม — แอปมือถือจะดึงค่า AWS Bangkok TURN ไปใช้ **อัตโนมัติ** ทันทีที่กด Connect โหมด **WebRTC (H.264/UDP)**!
