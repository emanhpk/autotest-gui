# HomeScreen AutoTest (GUI)

Ứng dụng giao diện (egui) để chạy `auto-test.sh` trên **Linux, macOS, Windows** thay cho dòng lệnh.

- Logic test vẫn là `auto-test.sh`, các test case (danh sách, thứ tự, các bước) nằm trong `auto-test.yaml`; ứng dụng
  nhúng sẵn script + `auto-test.yaml` + `TestFullscreen.apk` + `FakeMap.apk`, nên chỉ cần một file chạy. Đặt một bản
  `auto-test.sh` / `auto-test.yaml` khác cạnh file chạy thì ứng dụng dùng bản đó (sửa script / test case không cần build
  lại); danh sách TC trên màn hình lấy từ file YAML đang dùng, file được truyền cho script bằng `--tc-file`.
- "Nâng cao" → "File test case (YAML)": chọn file test case khác (luôn sửa được, kể cả khi các ô app đang khóa); danh
  sách TC tải lại theo file đó, lựa chọn được nhớ cho lần mở sau, nút "Mặc định" để dùng lại `auto-test.yaml`.
- Chọn thiết bị adb, chọn TC: thiết bị Connect Wide chỉ hiện bộ TC_W, Connect Standard/Lite chỉ hiện bộ TC_SL
  (thiết bị khác / chưa nhận ra thì hiện cả hai), "Kiểm tra môi trường", "Chạy", xem log trực
  tiếp, kết quả từng TC (bấm vào bất cứ đâu trên ô TC để chọn / bỏ chọn), mở `report.html` (chi tiết từng bước, ảnh lỗi).
- "Nâng cao": mọi app mà bộ TC dùng (Map/Navi, App 1, App 1 mở/đóng, App 2, app chỉ chạy ngang, Camera; Phone,
  Vehicle control cho Connect S/L; Bluetooth music, Call, Manual, Gleo cho Connect Wide), để trống = tự dò trên thiết
  bị; chỉ hiện app của bộ TC đang dùng. Chọn file APK chỉ có cho 2 app test cài lên xe: HomeScreen Guide
  (TestFullscreen.apk) và Map bên thứ 3 (FakeMap.apk).
- Ngôn ngữ: Tiếng Việt hoặc English. Lần đầu mở ứng dụng hỏi ngôn ngữ trước khi hiện màn hình chính; lựa chọn được
  lưu (file `language` trong thư mục của ứng dụng) và đổi lại được ở góc trên bên phải. Log và `report.html` do
  `auto-test.sh` viết nên vẫn bằng tiếng Việt.
- Chỉ chạy một bản ứng dụng: mở lần nữa thì cửa sổ đang mở được đưa lên trước (khóa `instance.lock` trong thư
  mục của ứng dụng, hệ điều hành tự nhả khi ứng dụng thoát, kể cả khi bị crash). Trên Linux Wayland (GNOME/KDE)
  cửa sổ chỉ được đưa lên khi mở từ dock / menu ứng dụng / trình quản lý file (desktop cấp "activation token");
  mở bằng lệnh trong terminal thì desktop không cho ứng dụng tự lấy focus. Lối tắt menu: file `autotest-gui.desktop`
  (`app_id` = `autotest-gui`) trong `~/.local/share/applications`.
- "Dừng": script dừng sau bước hiện tại và trả lại gear / safety mode / dev mode cho xe (dùng `--stop-file`,
  chạy được trên cả Windows). Đóng cửa sổ khi đang chạy cũng dừng theo cách này.

## Lần đầu mở ứng dụng: tự cài những gì máy còn thiếu

Ứng dụng tự kiểm tra máy tính; thiếu gì thì hiện hộp thoại liệt kê, bấm **Cài đặt** là tự cài. Bước nào cần
quyền quản trị thì hệ điều hành hiện hộp thoại xin quyền của chính nó - chỉ cần đồng ý.
Mọi thành phần trong bảng dưới đều **bắt buộc**: khi còn thiếu bất kỳ mục nào, hộp thoại không đóng được (không có nút
đóng, Esc / bấm ra ngoài không có tác dụng, phần còn lại của ứng dụng bị khóa): chỉ có **Cài đặt** hoặc
**Thoát ứng dụng** (máy nào không tự cài được một mục thì dòng đó ghi cách cài tay; cài xong mở lại ứng dụng). Mở lại bất cứ lúc nào bằng nút **Thành phần máy tính** trên thanh trên cùng.

| | Linux | macOS | Windows |
|---|---|---|---|
| Xin quyền | 1 hộp thoại mật khẩu (pkexec) cho tất cả | không cần (Python: hộp thoại cài của Apple) | UAC |
| bash | có sẵn | có sẵn | Git for Windows: winget, không có winget thì bộ cài GitHub |
| adb | trình quản lý gói (apt/dnf/pacman/zypper) | Platform-Tools của Google | Platform-Tools của Google |
| Python 3 | trình quản lý gói | Command Line Tools của Apple | winget, không có thì bộ cài python.org (cho người dùng hiện tại) |
| Pillow | trình quản lý gói, không được thì pip --user | pip --user | pip --user |
| ffmpeg | trình quản lý gói, không được thì bản dựng sẵn (BtbN) | Homebrew, không có thì bản dựng sẵn (martin-riedl.de) | winget, không có thì bản dựng sẵn (BtbN) |
| Quyền USB cho adb | udev rule `/etc/udev/rules.d/51-autotest-adb.rules` | - | - |

Platform-Tools và ffmpeg bản dựng sẵn được đặt trong thư mục của ứng dụng (`~/.local/share/autotest-gui`, `~/Library/Application Support/autotest-gui`,
`%LOCALAPPDATA%\autotest-gui`) và chỉ được dùng khi máy chưa có adb / ffmpeg nào khác.
Biến môi trường `AUTOTEST_BASH` chỉ định bash khác nếu cần.

Pillow và ffmpeg tạm thời là thành phần **không bắt buộc** trong "Thành phần máy tính" (cài lâu;
`PILLOW_FFMPEG_OPTIONAL` trong `src/setup.rs`): vẫn được liệt kê, thiếu thì ghi "chưa có - bỏ qua được", không chặn ứng
dụng, chỉ cài khi tick ô "cài". Test vẫn chạy được khi thiếu chúng; tự cài bằng tay: Ubuntu
`sudo apt install -y python3-pil ffmpeg`, macOS `python3 -m pip install --user pillow` + `brew install ffmpeg`, Windows
`python -m pip install --user pillow` + `winget install -e --id Gyan.FFmpeg`.

Những việc không ứng dụng nào làm thay được: bấm "Allow USB debugging" trên thiết bị lần đầu; trên Windows, driver USB
của thiết bị (nếu Windows không tự nhận).

## Build

Cần Rust (https://rustup.rs). Trên Linux cần thêm trình biên dịch C: `sudo apt install build-essential`.

```bash
cd autotest-gui
cargo build --release
# file chạy: target/release/autotest-gui  (Windows: autotest-gui.exe)
```

Build cả 3 hệ điều hành: đẩy thư mục `AutoTest/` lên GitHub và chạy workflow
`.github/workflows/autotest-gui.yml` (tab Actions) - file chạy của từng hệ điều hành nằm trong mục Artifacts.

macOS: workflow tạo file cài đặt `HomeScreen-AutoTest-macOS-<version>.dmg` (artifact `autotest-gui-macos`, một app chạy
được trên cả Apple Silicon và Intel, macOS 11+), đóng gói bằng `macos/make-app.sh`. Chỉ cần gửi file `.dmg`: mở ra, kéo
app vào Applications. App chưa ký bằng chứng chỉ Apple Developer nên lần đầu macOS chặn - cách mở có trong
`HUONG-DAN-CAI-DAT.txt` đi kèm trong `.dmg` (chuột phải > Open / "Open Anyway", hoặc
`xattr -dr com.apple.quarantine "/Applications/HomeScreen AutoTest.app"`).

## Kiểm tra giao diện không cần bấm tay (cho người phát triển)

`AUTOTEST_SCREENSHOT=ui.ppm ./autotest-gui` chụp cửa sổ sau khi khởi động rồi thoát;
thêm `AUTOTEST_SELFTEST=check` để ứng dụng tự bấm "Kiểm tra môi trường", hoặc `AUTOTEST_SELFTEST=install` để tự bấm
"Cài đặt" trong hộp thoại thành phần, rồi chụp khi chạy xong.
`AUTOTEST_LANG=vi|en` chọn ngôn ngữ mà không hỏi và không lưu.
