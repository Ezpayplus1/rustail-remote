# Remote เข้าเครื่องตัวเองด้วย RustDesk + Tailscale

Tailscale เชื่อมเครื่องของคุณเข้าด้วยกันเป็นเครือข่ายส่วนตัว ส่วน RustDesk ใช้ดูและควบคุมหน้าจอผ่านเครือข่ายนั้น
ใช้กับเครื่องของคุณเอง หรือเครื่องที่เจ้าของอนุญาตเท่านั้น

## 1. ติดตั้งบนเครื่องที่จะถูกควบคุม

ทำตอนอยู่หน้าเครื่อง และล็อกอินเข้าเดสก์ท็อปไว้ ต้องมีบัญชี Tailscale (สมัครได้ตอนล็อกอินครั้งแรก)

**Windows 10/11 (64-bit):** ดับเบิลคลิก `install-windows.cmd` แล้วกด Yes
ถ้าขึ้น "Windows protected your PC" ให้กด More info > Run anyway

**macOS 13 ขึ้นไป และ Linux ที่ใช้ systemd** (Debian/Ubuntu, Fedora, openSUSE, Arch): เปิด Terminal
พิมพ์ `bash` เว้นวรรค ลากไฟล์ `install.sh` มาวาง แล้วกด Enter

จากนั้นล็อกอิน Tailscale ตามที่หน้าจอบอก

ตอนจบจะแสดง **ที่อยู่** (100.x.x.x) กับ **รหัสผ่าน** ให้จดไว้ แล้วทำต่ออีกสองอย่าง:

1. ในหน้าเว็บที่สคริปต์เปิดให้ (<https://login.tailscale.com/admin/machines>) กด ... ท้ายชื่อเครื่องนี้ > **Disable key expiry** ถ้าไม่ทำ เครื่องจะหลุดเมื่อครบอายุ
2. ลองต่อจากเครื่องอื่น รีสตาร์ต แล้วลองอีกครั้ง ก่อนออกห่างจากเครื่อง

## 2. ต่อเข้าไปจากเครื่องอื่น

ติดตั้งทั้งสองแอปบนเครื่องที่จะใช้ควบคุม แล้วล็อกอิน Tailscale ด้วย**บัญชีเดียวกัน**:

| เครื่องที่ใช้ควบคุม | Tailscale | RustDesk |
|---|---|---|
| Windows / Mac / Linux | <https://tailscale.com/download> | <https://github.com/rustdesk/rustdesk/releases> |
| Android | Play Store | ไฟล์ `.apk` จากลิงก์ด้านบน |
| iPhone / iPad | App Store | App Store |

เปิด Tailscale ให้ขึ้นว่าเชื่อมต่อ > เปิด RustDesk > ใส่**ที่อยู่** 100.x.x.x ในช่อง ID > Connect > ใส่รหัสผ่าน

ไอคอนโล่สีแดงเป็นเรื่องปกติ แปลว่า RustDesk ไม่ได้เข้ารหัสเองตอนต่อด้วย IP แต่ Tailscale เข้ารหัสให้แล้ว

## สิ่งที่สคริปต์เปลี่ยนในเครื่อง

- ติดตั้งสองโปรแกรมและให้เริ่มพร้อมเครื่อง ถ้ามีอยู่แล้วจะไม่ติดตั้งทับ
- RustDesk รับเฉพาะการต่อจากที่อยู่ Tailscale และรหัสถาวรเท่านั้น **ต่อด้วยเลข ID แบบปกติจะไม่ได้**
- ปิด sleep: Windows/Mac เฉพาะตอนเสียบปลั๊ก ส่วน Linux ปิดทั้งหมด รวมถึงตอนใช้แบตเตอรี่
- รันซ้ำได้ แต่จะได้รหัสผ่านใหม่ทุกครั้ง

เปิด sleep กลับบน Linux:

```bash
sudo systemctl unmask sleep.target suspend.target hibernate.target hybrid-sleep.target
```

## แก้ปัญหา

- **ต่อไม่ได้:** ดูในหน้า admin ของ Tailscale ว่าทั้งสองเครื่องขึ้น Connected ถ้าเครื่องปลายทางดับหรือไม่มีเน็ต จะเข้าไม่ได้
- **"Your IP is blocked by the peer":** ไม่ได้ต่อผ่าน Tailscale ให้ใช้ที่อยู่ 100.x.x.x
- **Mac เห็นภาพแต่คลิกไม่ได้ หรือจอดำ:** System Settings > Privacy & Security เปิด RustDesk ทั้งใน Accessibility และ Screen Recording
- **Mac หลังรีสตาร์ต:** ถ้าเปิด FileVault ต้องใส่รหัสที่หน้าเครื่องก่อน จึงจะ remote เข้าได้ และให้เปิด "Launch Tailscale at login" ใน Tailscale
- **Laptop:** การพับจออาจยังทำให้เครื่องหลับ ให้เปิดฝาทิ้งไว้
- **Linux Wayland จอดำ:** ใน RustDesk ไปที่ Settings > General > เปิด "Use DRM screen capture" หรือเลือก session แบบ X11/Xorg ตอนล็อกอิน
- **Fedora/RHEL ที่เปิด SELinux:** ถ้าต่อแล้วใช้ไม่ได้ ดู <https://rustdesk.com/docs/en/client/linux/>
- **Android เป็นเครื่องถูกควบคุม:** ทำได้ แต่ต้องกดอนุญาตที่เครื่องทุกครั้งที่เปิดแอป ส่วน iPhone/iPad ถูกควบคุมไม่ได้
