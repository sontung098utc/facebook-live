# FBLiveBeauty

Ứng dụng iPhone (iOS 16+) nội bộ chuyên dụng để phát **Facebook Live** lên **Fanpage** và **Nick cá nhân**, tích hợp bộ lọc làm đẹp thời gian thực (sáng da, khử ám vàng, trong trẻo, mịn da tự nhiên) bằng Metal/CoreImage và giao thức RTMPS ổn định qua HaishinKit.

---

## 1. Hướng dẫn lấy Facebook Persistent Stream Key (Khóa luồng cố định)

Để phát trực tiếp từ **FBLiveBeauty**, bạn cần lấy **Khóa luồng (Stream Key)** từ Facebook Live Producer. Khuyên dùng **Khóa luồng cố định (Persistent Stream Key)** để chỉ cần cài đặt một lần và tái sử dụng cho các buổi live sau.

### Cách lấy cho Fanpage và Nick cá nhân

1. Mở trình duyệt trên máy tính (hoặc chế độ máy tính trên điện thoại) và truy cập:
   **https://www.facebook.com/live/producer**
2. **Chọn nơi đăng phát trực tiếp** ở góc trên bên trái:
   - **Nick cá nhân:** Chọn *Đăng trên dòng thời gian (Post on your timeline)*.
   - **Fanpage:** Chuyển sang tài khoản Fanpage của bạn trước, hoặc chọn *Đăng lên Trang bạn quản lý (Post on a Page you manage)* rồi chọn đúng Fanpage.
   - *(Lưu ý: Mỗi Fanpage và Nick cá nhân có một Stream Key riêng. Bạn có thể lưu tất cả vào danh sách kênh trong app FBLiveBeauty để chuyển đổi nhanh.)*
3. Trong mục **Chọn nguồn video (Select a video source)**, chọn **Phần mềm phát trực tiếp (Streaming software)**.
4. Mở mục **Cài đặt nâng cao (Advanced Settings)** ngay bên dưới phần Khóa luồng và **bật tùy chọn**:
   - **Khóa luồng cố định (Persistent Stream Key)** ✅
5. Nhấn **Sao chép (Copy)** tại ô **Khóa luồng (Stream Key)**.
   - **URL máy chủ (Server URL)** mặc định của Facebook là:
     `rtmps://live-api-s.facebook.com:443/rtmp/` *(đã được cài sẵn trong app, bạn không cần chỉnh sửa)*.
6. Mở app **FBLiveBeauty** trên iPhone → chọn tên kênh ở góc trên → **Thêm kênh** → đặt tên kênh, chọn loại (**Fanpage** hoặc **Nick cá nhân**), nhấn **Dán từ Clipboard** để dán Stream Key và lưu lại.

> **Lưu ý bảo mật:** Không chia sẻ Stream Key cho người lạ vì bất kỳ ai có khóa này đều có thể phát trực tiếp lên kênh của bạn. Nếu lỡ lộ khóa, hãy vào lại Facebook Live Producer và nhấn **Đặt lại (Reset)** khóa luồng.

---

## 2. Hướng dẫn Build ứng dụng

### Cách A: Build tự động trên GitHub Actions (Dành cho máy Windows — Không cần máy Mac)

Dự án đã cấu hình sẵn workflow `.github/workflows/ios-build.yml` chạy trên máy chủ macOS (`macos-14`) của GitHub.

1. Đẩy (push) mã nguồn này lên một repository trên **GitHub** (có thể để Private hoặc Public).
2. Vào tab **Actions** trên GitHub → chọn workflow **iOS Build & Unsigned IPA**.
3. Nhấn **Run workflow** (hoặc workflow sẽ tự chạy mỗi khi bạn push lên nhánh `main`/`master`).
4. Đợi khoảng 3–5 phút để GitHub build xong.
5. Vào lần chạy vừa hoàn thành, cuộn xuống mục **Artifacts** và tải về file **`FBLiveBeauty-unsigned-ipa`** (giải nén ra sẽ có file `FBLiveBeauty-unsigned.ipa`).

### Cách B: Build trực tiếp trên máy Mac bằng Xcode

**Yêu cầu:** macOS với Xcode 15.0+ và Homebrew.

```bash
# 1. Cài đặt XcodeGen (nếu chưa có)
brew install xcodegen

# 2. Tạo file Xcode project từ ios/project.yml
cd ios
xcodegen generate

# 3. Mở project bằng Xcode
open FBLiveBeauty.xcodeproj
```

Trong Xcode:
1. Chọn target **FBLiveBeauty** → tab **Signing & Capabilities**.
2. Chọn **Team** là Apple ID của bạn (có thể đổi Bundle Identifier nếu bị trùng, ví dụ `com.yourname.fblivebeauty`).
3. Cắm iPhone vào máy Mac, chọn thiết bị iPhone ở thanh trên cùng và nhấn **Run (`⌘ + R`)**.

---

## 3. Hướng dẫn cài đặt lên iPhone

### Chuẩn bị trên iPhone (iOS 16+)
- Bật **Chế độ nhà phát triển (Developer Mode)**: vào *Cài đặt → Quyền riêng tư & Bảo mật → Chế độ nhà phát triển* → Bật và khởi động lại máy.
- Sau khi cài app bằng Apple ID cá nhân, vào *Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị* → chọn email Apple ID của bạn → nhấn **Tin cậy (Trust)**.

### Cách 1: Cài bằng Sideloadly (Nhanh nhất trên Windows & Mac)
1. Tải và cài đặt **Sideloadly** (https://sideloadly.io) và **iTunes** (bản tải từ Apple, không phải Microsoft Store) trên Windows.
2. Tải file `FBLiveBeauty-unsigned.ipa` từ GitHub Actions.
3. Cắm iPhone vào máy tính qua cáp USB và chọn *Tin cậy máy tính này* trên iPhone.
4. Mở Sideloadly → kéo thả file `FBLiveBeauty-unsigned.ipa` vào → nhập Apple ID của bạn → nhấn **Start**.
5. *(Lưu ý: Với Apple ID miễn phí, chứng chỉ có hạn 7 ngày và cần nhấn Start ký lại hàng tuần; với Apple Developer Program $99/năm thì dùng được 1 năm).*

### Cách 2: Cài bằng AltStore (Tự gia hạn qua Wi-Fi)
1. Cài **AltServer** trên Windows/Mac (https://altstore.io) và cài **AltStore** lên iPhone.
2. Chuyển file `FBLiveBeauty-unsigned.ipa` sang iPhone (qua iCloud Drive, Zalo, hoặc AirDrop).
3. Mở **AltStore** trên iPhone → tab **My Apps** → nhấn dấu **`+`** ở góc trên bên trái → chọn file `FBLiveBeauty-unsigned.ipa`.
4. AltStore sẽ tự ký và cài đặt, đồng thời hỗ trợ tự động gia hạn mỗi khi iPhone và máy tính chung mạng Wi-Fi.

### Cách 3: Cài trực tiếp qua Xcode (Trên máy Mac)
- Làm theo **Cách B** ở mục 2, cắm cáp USB và nhấn Run (`⌘ + R`) trong Xcode.

### Cách 4: Phân phối nội bộ qua TestFlight (Cho đội ngũ nhiều iPhone)
Nếu có tài khoản **Apple Developer Program** ($99/năm):
1. Mở `ios/FBLiveBeauty.xcodeproj` trên Xcode, cấu hình **Team** và **Bundle Identifier** trên App Store Connect.
2. Chọn **Product → Archive** → nhấn **Distribute App → TestFlight & App Store**.
3. Mời thành viên nội bộ cài ứng dụng **TestFlight** trên iPhone để tải và cập nhật **FBLiveBeauty** dễ dàng (thời hạn 90 ngày mỗi bản build, không cần cắm máy tính).
