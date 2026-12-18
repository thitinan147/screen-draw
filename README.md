# screen-draw

screen-draw เป็นแอปสำหรับวาดทับหน้าจอ Mac เหมาะกับคนที่ต้องชี้ อธิบาย หรือไฮไลต์สิ่งที่อยู่บนจอ เช่น ผู้นำเสนอ ครู นักพัฒนา และทีมซัพพอร์ต ออกแบบมาสำหรับทั้งคนวาดเองและ AI agent ที่สั่งผ่านคำสั่ง CLI

![ตัวอย่างผลลัพธ์จริงจาก screen-draw annotate บนภาพแอปตัวอย่าง: ลูกศร กรอบสี่เหลี่ยม ปากกาเน้นข้อความ ปาดปิดข้อมูลลับ ป้ายตัวเลข 1–3 เส้นมือ และข้อความไทย+อังกฤษบนพื้นหลัง pill](docs/images/annotated-demo.png)

> **คนวาดกับ AI ใช้ผืนผ้าใบเดียวกัน:** ไม่ว่าคุณจะวาดเองหรือสั่งให้ AI วาดผ่าน CLI `screen-draw` ทั้งคู่ใช้เครื่องมือ ชุดสี สไตล์เส้น (`InkCore`) และผืนผ้าใบสดผืนเดียวกัน เส้นที่ AI วาดจึงกด `⌘Z` ย้อน วาดเติม ปล่อยคลิกทะลุ หรือล้างทิ้งด้วย `Esc` ได้เหมือนที่คุณวาดเองทุกอย่าง
>
> **ไม่ขอสิทธิ์ใดๆ:** ทั้งแอปและ CLI ไม่ขอสิทธิ์ Screen Recording และไม่ขอสิทธิ์ Accessibility (ไม่มีคำสั่งจับภาพหน้าจอในตัว และไม่มีคำสั่ง `doctor`)

แอปเป็นแอปเมนูบาร์บน macOS ที่เบา ใช้งานง่าย วาดอยู่บน panel โปร่งใสจอละบาน รองรับเส้นมือที่เกลาแล้ว ปากกาเน้นข้อความ ลูกศร กรอบสี่เหลี่ยม ปาดปิดข้อมูลลับ ป้ายตัวเลขเรียงลำดับ และข้อความพร้อมพื้นหลัง pill คมชัด (รองรับภาษาไทยเต็มรูปแบบ)

## วิธีติดตั้ง

ใช้ได้เฉพาะ Mac และต้องเป็น macOS 14 ขึ้นไป

1. **ดาวน์โหลดและติดตั้ง:** เปิดหน้า [Releases](https://github.com/thitinan147/screen-draw/releases) แล้ว download `ScreenDraw.dmg` เปิดไฟล์ .dmg แล้วลาก `ScreenDraw` ไปที่ Applications
2. **เปิดครั้งแรก (Open Anyway):** แอปยังไม่ได้ sign หรือ notarize กับ Apple ตอนเปิดครั้งแรก Gatekeeper จึงเตือน เป็นเรื่องปกติ เลือกทางใดทางหนึ่งด้านล่าง

   **ทางที่ 1 — System Settings**

   1. double-click แอปก่อน ถ้ามีหน้าต่างเตือนให้กด Done หรือ Cancel
   2. ไปที่ System Settings > Privacy & Security แล้วเลื่อนลงไปที่ Security
   3. กด Open Anyway
   4. ใส่รหัสผ่านเครื่องหรือใช้ Touch ID แล้วยืนยัน

   ปุ่ม Open Anyway ขึ้นทันทีหลังลองเปิดแอป และกดได้ภายในประมาณ 1 ชั่วโมง ถ้าไม่เห็นปุ่มให้เปิดแอปอีกครั้งแล้วกลับมาดู

   **ทางที่ 2 — Terminal (ถ้าไม่สะดวกใช้ System Settings)**

   ```
   xattr -dr com.apple.quarantine /Applications/ScreenDraw.app
   ```

   คำสั่งนี้ลบเครื่องหมาย quarantine ที่ macOS ติดไว้กับไฟล์ที่ download มาจากอินเทอร์เน็ต จากนั้นเปิดแอปได้ตามปกติ

3. **เปิดแอป:** เปิด `ScreenDraw` จาก Applications แล้วดูว่ามีไอคอนปลายดินสอขึ้นที่แถบเมนูด้านบนของจอ (แอปไม่มีไอคอนบน Dock)

## ใช้งานพื้นฐานใน 5 นาที

กด **⌃⌥B** เพื่อเริ่มวาด ใช้เมาส์วาดบนจอ แล้วกด **Esc** เมื่อต้องการล้างเส้นทั้งหมดและออกจากโหมดวาด

ไอคอนบนแถบเมนูมี **Toggle Draw**, **Auto-Fade**, **Clear**, **Open at Login** และ **Quit** และแสดงสถานะชัดเจน 3 แบบ:

1. **ว่าง / คลิกทะลุ** (ไอคอนปลายดินสอสีปกติ): ไม่มีเส้นบนจอ คลิกใช้งานแอปด้านล่างได้ตามปกติ
2. **กำลังวาด** (ไอคอนวงกลมทึบสีแดง): โหมดวาดกำลังเปิดอยู่ รับเมาส์และคีย์ลัดการวาด
3. **คลิกทะลุแต่ยังมีเส้นค้างอยู่บนจอ** (ไอคอนวงกลมโปร่งสีส้ม): ออกจากโหมดวาดเพื่อคลิกแอปด้านล่างต่อได้ โดยเส้นที่วาดไว้ยังแสดงค้างอยู่บนหน้าจอ

ความต่างระหว่าง **⌃⌥B** กับ **Esc**:

- **⌃⌥B** ใช้สลับระหว่างโหมดวาดกับโหมดคลิกทะลุ **โดยไม่ลบเส้นบนจอ** เหมาะเวลาอยากวงหรือชี้จุดแล้วสลับไปคลิกเลื่อนหน้าเว็บ/สไลด์ต่อ จากนั้นกด **⌃⌥B** อีกครั้งเพื่อวาดเพิ่ม
- **Esc** (ในโหมดวาด) ใช้ **ออกจากโหมดวาดพร้อมล้างเส้นทั้งหมด** และกลับสู่สถานะว่าง (ยกเว้นขณะเปิดกล่องพิมพ์ข้อความอยู่ จะยกเลิกเฉพาะข้อความที่กำลังพิมพ์)

### ปุ่มคีย์ลัด

| ปุ่ม | เมื่อไหร่ | ทำอะไร |
| --- | --- | --- |
| ⌃⌥B | ทั้งระบบ | สลับโหมดวาด ↔ คลิกทะลุ (เส้นยังค้างอยู่บนจอ) |
| Esc | โหมดวาด | ออกจากโหมดวาดและล้างรูปทั้งหมด (หรือยกเลิกกล่องข้อความที่กำลังพิมพ์) |
| F | โหมดวาด | เส้นมือ (Freehand) |
| H | โหมดวาด | ปากกาเน้นข้อความโปร่งแสง (Highlighter) |
| A | โหมดวาด | ลูกศร (Arrow) — หัวลูกศรปรับขนาดตามความหนาเส้น |
| R | โหมดวาด | กรอบสี่เหลี่ยม (Rectangle) |
| X | โหมดวาด | ปาดปิดข้อมูลลับแบบสีทึบ (Solid Redact) |
| N | โหมดวาด | ป้ายตัวเลขเรียงลำดับ 1, 2, 3... (คลิกหรือลากวาง; Undo ไม่ข้ามเลข และรีเซ็ตเป็น 1 เมื่อล้างจอ) |
| T | โหมดวาด | ข้อความ คลิกวางแล้วพิมพ์ Enter หรือคลิกที่อื่นเพื่อยืนยัน (พื้นหลัง pill คมชัด รองรับสระ/วรรณยุกต์ไทย) |
| 1–6 | โหมดวาด | เลือกสี: 1 แดง, 2 เหลือง, 3 เขียว, 4 น้ำเงิน, 5 ขาว, 6 ดำ |
| ⌘1–⌘6 | โหมดวาด / ขณะพิมพ์ข้อความ | เปลี่ยนสีได้ทันทีแม้กำลังพิมพ์ข้อความอยู่ |
| [ / ] | โหมดวาด | ลด / เพิ่มขนาด (ความหนาเส้น, ไฮไลต์, หัวลูกศร, ฟอนต์, ขนาดป้ายตัวเลข) |
| ⌘[ / ⌘] | โหมดวาด / ขณะพิมพ์ข้อความ | ลด / เพิ่มขนาดของทุกเครื่องมือในโหมดวาด และลด / เพิ่มขนาดตัวอักษรสดๆ ขณะพิมพ์ข้อความ |
| ⌘Z | โหมดวาด | ย้อนรูปทีละรูป |
| ⌘F | โหมดวาด | เปิด/ปิด Auto-Fade (ค่าเริ่มต้นปิด; เส้นที่วาดใหม่จะค้าง ~2.5 วินาทีแล้วค่อยๆ จางใน ~0.5 วินาที) |

คีย์ลัดเครื่องมือ สี และขนาดทั้งหมดอ้างอิงจากตำแหน่งปุ่มบนคีย์บอร์ดกายภาพ (physical keyCode) จึงใช้งานได้ทันทีแม้เปิดแป้นพิมพ์ภาษาไทยอยู่ และขณะกำลังพิมพ์ข้อความ ปุ่มตัวอักษรและตัวเลข 1–6 พิมพ์ได้ตามปกติไม่ชนคีย์ลัด

> **หมายเหตุด้านสิทธิ์ (Permission-Free):** `⌘Z` (Undo) และ `Esc` (ล้างและออก) ทำงานภายในโหมดวาด (`⌃⌥B`) โดย **ไม่ต้องขอ macOS Accessibility permission** และทั้งแอปและ CLI **ไม่ขอสิทธิ์ Screen Recording** (ไม่มีคำสั่งจับภาพหน้าจอในตัว และไม่มีคำสั่ง `doctor`)

## การใช้งาน CLI (`screen-draw`)

โปรเจกต์มี CLI binary ชื่อ `screen-draw` แชร์ core เดียวกับ `ScreenDraw.app` สำหรับสั่งวาดทับหน้าจอสดผ่าน Local Unix Domain Socket, วาด annotation ลงไฟล์ PNG แบบ headless และค้นหาตำแหน่งข้อความด้วย Apple Vision OCR

หลังรัน `./scripts/make-app.sh` จะได้ binary ที่ `dist/screen-draw` และใน bundle ที่ `dist/ScreenDraw.app/Contents/MacOS/screen-draw` (หรือหลังติดตั้งแอปอยู่ที่ `/Applications/ScreenDraw.app/Contents/MacOS/screen-draw`)

ถ้าต้องการเรียกคำสั่ง `screen-draw` จาก Terminal ได้ทุกที่ หลังลากแอปลง Applications แล้วให้สร้าง symlink ครั้งเดียว:

```bash
mkdir -p ~/.local/bin
ln -sf /Applications/ScreenDraw.app/Contents/MacOS/screen-draw ~/.local/bin/screen-draw
screen-draw --version
```

### 1. วาดทับหน้าจอสด (`show` / `clear`)

สื่อสารกับ `ScreenDraw.app` ผ่าน Local Unix domain socket ที่ `~/Library/Caches/ScreenDraw/ipc.sock` (โฟลเดอร์สิทธิ์ `0700`, ไม่ใช้ `screendraw://` URL scheme)

```bash
# ส่ง JSON batch ของ marks จากไฟล์หรือ stdin
screen-draw show marks.json --display main --units pt --duration 5 --launch

# แทนที่กลุ่มเดิม หรือแปลงพิกัดจาก pixel บนจอ Retina 2x อัตโนมัติ
cat marks.json | screen-draw show --group guide --replace --display active --units px

# ล้างเฉพาะกลุ่ม หรือล้างทั้งหมด
screen-draw clear --group guide
screen-draw clear
```

Options ของ `show`:
- `--replace` — ล้าง mark เดิมก่อนแสดงชุดใหม่ (หรือล้างเฉพาะ `--group` เมื่อใช้คู่กัน)
- `--group <name>` — จัดกลุ่ม mark เพื่อลบหรือแทนที่เฉพาะกลุ่มได้
- `--display <index|main|active>` — เลือกจอเป้าหมายสำหรับ multi-monitor (ค่าเริ่มต้น `main`)
- `--units pt|px` — หน่วยพิกัด (ค่าเริ่มต้น `pt`; เมื่อใช้ `px` จะแปลงแบบ Retina-aware ตาม `backingScaleFactor` ของจอนั้น)
- `--duration <seconds>` — ตั้งเวลาหายอัตโนมัติ (auto-expire)
- `--launch` — เปิด `ScreenDraw.app` อัตโนมัติและรอ socket พร้อมหากยังไม่รัน

ตัวอย่าง JSON batch (รองรับทั้ง 7 แบบ: `freehand`, `arrow`, `rect`, `text`, `highlighter`, `redact`, `badge` โดยใช้พิกัด top-left):

```json
[
  { "type": "freehand", "color": "red", "size": 2, "points": [[40, 40], [120, 70], [200, 50]] },
  { "type": "arrow", "color": "blue", "from": [60, 120], "to": [240, 120] },
  { "type": "rect", "color": "green", "x": 260, "y": 80, "width": 180, "height": 90 },
  { "type": "highlighter", "color": "yellow", "size": 3, "points": [[60, 200], [320, 200]] },
  { "type": "redact", "color": "black", "x": 260, "y": 210, "width": 180, "height": 40 },
  { "type": "badge", "color": "red", "number": 1, "x": 470, "y": 110 },
  { "type": "text", "color": "white", "x": 60, "y": 270, "text": "จุดสำคัญ (กดปุ่มนี้)" }
]
```

### 2. วาดลงไฟล์ PNG แบบ Headless (`annotate`)

วาด JSON batch ชุดเดียวกันลงบน `<input.png>` ด้วย CoreGraphics/CoreText โดยไม่ต้องเปิดหน้าต่าง GUI และเขียนเป็นไฟล์ใหม่ที่ `<output.png>` เสมอ (ปฏิเสธการเขียนทับ `<input.png>`)

```bash
screen-draw annotate input.png -o output.png marks.json
cat marks.json | screen-draw annotate input.png -o output.png
```

### 3. ค้นหาตำแหน่งข้อความในรูปด้วย Apple Vision OCR (`find`)

รองรับภาษาไทยและอังกฤษอัตโนมัติ (`automaticallyDetectsLanguage = true`) คืน word/substring bounding box ในพิกัด pixel แบบ top-left (`{x, y, width, height}`)

```bash
screen-draw find screenshot.png "ตั้งค่า" --json
screen-draw find screenshot.png "Submit" --json --nth 2
```

ภาพด้านล่างคือผลลัพธ์จริงจาก Terminal ของ `screen-draw 0.2.0` (แสดง `--version`, `annotate --help`, การ annotate ไฟล์ตัวอย่าง และ JSON ที่ `find` คืนมาจาก Apple Vision OCR):

![ผลลัพธ์จริงของ screen-draw CLI: --version, annotate --help, annotate และ find --json](docs/images/cli-demo.png)

## สำหรับนักพัฒนา: build จาก source

### เปิดใน Xcode

ที่รากโปรเจกต์:

```
open Package.swift
```

เลือก scheme **ScreenDraw** แล้วกด Run

### รันด้วยคำสั่ง

```bash
# เปิดแอปเมนูบาร์
swift run ScreenDraw

# รัน CLI
swift run screen-draw --help
```

### การรัน Tests และ Build

```bash
# รัน unit & integration tests (รองรับเครื่องที่ติดตั้งเฉพาะ Command Line Tools)
swift test -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks

# Build ScreenDraw.app + screen-draw CLI (ระบุ VERSION ได้ถ้ายังไม่ได้ติด tag)
VERSION=0.2.0 ./scripts/make-app.sh
```

### หมายเหตุ CI

CI build แอปบน macOS ทุก PR และทุกครั้งที่ push เข้า `main` และทุกครั้งที่ push tag `v*` จะแนบ `ScreenDraw.dmg` เข้า [Releases](https://github.com/thitinan147/screen-draw/releases)

## Configuration

screen-draw ไม่มีไฟล์ config และไม่บันทึกการตั้งค่าลง `UserDefaults` สิ่งที่ปรับได้มีดังนี้:

- **เมนูบนแถบเมนู:** **Toggle Draw**, **Auto-Fade**, **Clear**, **Open at Login** และ **Quit**
- **Auto-Fade:** ค่าเริ่มต้นปิด เปิด/ปิดได้ด้วย `⌘F` ในโหมดวาด หรือจากเมนู เมื่อเปิดอยู่ เส้นที่วาดใหม่จะค้าง 2.5 วินาทีแล้วค่อยๆ จางใน 0.5 วินาที (`InkFade.holdDuration = 2.5`, `InkFade.fadeDuration = 0.5`)
- **Open at Login:** เปิด/ปิดจากเมนู ใช้ `SMAppService.mainApp` ของ macOS สถานะถูกเก็บโดยระบบ ไม่ได้เก็บในแอป
- **IPC socket:** `ScreenDraw.app` กับ CLI `screen-draw` คุยกันผ่าน `~/Library/Caches/ScreenDraw/ipc.sock` เป็นค่าเริ่มต้น เปลี่ยน path ได้ด้วยตัวแปรแวดล้อม `SCREENDRAW_SOCKET` หรือ flag `--socket <path>` ของ `show` และ `clear` (path ต้องสั้นกว่า 104 bytes)

## Contributing

1. Fork repo นี้ แล้วสร้าง branch จาก `main`
2. แก้โค้ดหรือเอกสาร แล้วรันเทสให้ผ่าน:

   ```bash
   swift test -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks
   ```

3. Push branch ขึ้น fork ของคุณ แล้วเปิด Pull Request ไปที่ `main` ของ `thitinan147/screen-draw`

## License

โปรเจกต์นี้ใช้ [MIT License](LICENSE) ดูรายละเอียดในไฟล์ `LICENSE` ที่รากโปรเจกต์

---

## English Overview (v0.2.0)

**screen-draw** is a Mac app for drawing on top of your screen, made for presenters, teachers, developers, and support staff who need to point at, explain, or highlight what is on screen. It is built for both humans drawing by hand and AI agents commanding it via CLI.

![Real output of screen-draw annotate on a sample app mockup: arrow, rectangle, highlighter, solid redact, numbered badges 1–3, freehand, and Thai+English text on the translucent dark pill](docs/images/annotated-demo.png)

You can draw yourself, or ask an AI to draw through the `screen-draw` command-line tool. Both use the same tools, colors, and live canvas, so anything an AI draws can be undone (`⌘Z`), drawn over, left click-through (`⌃⌥B`), or cleared (`Esc`) just like your own strokes. Neither the app nor the CLI asks for macOS **Screen Recording** or **Accessibility** permissions, and there is no built-in screen capture or `doctor` command.

### Install (macOS 14+)

1. Download `ScreenDraw.dmg` from [Releases](https://github.com/thitinan147/screen-draw/releases), open it, and drag `ScreenDraw` to Applications.
2. The first time you open the app, macOS warns you because the download is not notarized by Apple. This is expected: open **System Settings → Privacy & Security**, scroll to Security, and click **Open Anyway** (or run `xattr -dr com.apple.quarantine /Applications/ScreenDraw.app` in Terminal).
3. Launch `ScreenDraw`. A pencil icon appears in the menu bar at the top of the screen (there is no Dock icon).

### Quick start (5 minutes)

- Press `⌃⌥B` to start drawing, and press it again to switch to click-through **without removing your strokes**, so you can scroll a page or slide and then draw again.
- Press `Esc` while drawing to clear everything and leave draw mode.
- The menu bar icon shows three states: idle / click-through (normal pencil), drawing (solid red circle), and click-through with strokes still on screen (hollow orange circle). The menu has Toggle Draw, Auto-Fade, Clear, Open at Login, and Quit.
- Tools while drawing: Freehand (`F`), Highlighter (`H`), Arrow (`A`), Rectangle (`R`), Solid Redact (`X`), Numbered Badges (`N`), Text with a translucent pill (`T`).
- Colors `1–6` (live `⌘1–⌘6` while typing text), size `[`/`]` (live `⌘[`/`⌘]`), Undo `⌘Z`, Auto-Fade `⌘F`.
- Tool, color, and size shortcuts follow physical key positions, so they work on Thai keyboard layouts too. See the Thai shortcut table above for the full list.

### CLI quick start

To call `screen-draw` from Terminal anywhere, link it once:

```bash
mkdir -p ~/.local/bin
ln -sf /Applications/ScreenDraw.app/Contents/MacOS/screen-draw ~/.local/bin/screen-draw
```

- `screen-draw show marks.json --display main --units pt --duration 5 --launch` draws on the live screen (also supports `--replace`, `--group`, `--units px` Retina-aware)
- `screen-draw clear [--group <name>]` clears the live screen
- `screen-draw annotate input.png -o output.png marks.json` draws on a PNG and writes a new file (never overwrites the input)
- `screen-draw find screenshot.png "Submit" --json [--nth 2]` finds Thai/English text in an image with Apple Vision OCR (top-left pixel coordinates)

Real CLI session output (`screen-draw 0.2.0`):

![Real screen-draw CLI output: --version, annotate --help, annotate, and find --json](docs/images/cli-demo.png)

### Configuration, Contributing, License

- **Configuration:** there is no config file. Auto-Fade is off by default and can be toggled with `⌘F` or the menu. Open at Login is toggled from the menu. The app and CLI talk over `~/Library/Caches/ScreenDraw/ipc.sock`, which can be changed with `SCREENDRAW_SOCKET` or `--socket <path>`.
- **Contributing:** fork the repo, create a branch from `main`, run `swift test`, and open a Pull Request against `main`.
- **License:** [MIT License](LICENSE).
