# iOS reader: quản lý tài khoản trên website

Luồng đã chọn: người dùng mua VIP trên website, rồi đăng nhập cùng email trong
DramaRU để xem nội dung. Bản iOS không bán xu/VIP trong app. Android tại Nga dùng
luồng T-Kassa riêng. Thưởng miễn phí/ví là các công tắc riêng, không tự bật mua hàng.

## Mã đã có

- `ReaderAccountLinkBridge` trong AppDelegate dùng StoreKit `ExternalLinkAccount`.
- Hồ sơ chỉ hiện một liên kết màu xanh, gạch dưới, có tên miền, với cùng nội dung
  `Управление аккаунтом на <domain>`. Không có giá hoặc lời chào bán cạnh liên kết.
- Trước khi hiện liên kết: iOS 16+, `AppStore.canMakePayments`, cấu hình plist hợp
  lệ và `ExternalLinkAccount.canOpen == true`. Dart yêu cầu `IOS_READER_MODE=true`,
  mua hàng bị tắt và `IOS_ACCOUNT_LINK_URL` khớp chính xác URL native.
- Khi bấm, gọi `ExternalLinkAccount.open()` ngay, không gọi `canOpen` lại trong
  thao tác bấm. StoreKit hiện bảng thông báo chuẩn rồi mới mở trình duyệt mặc định.
  Không có đường dự phòng tự mở Safari/WebView nếu StoreKit từ chối.
- App cập nhật ví/VIP khi quay lại. Trình phát đang ở tập khóa tải lại quyền xem;
  người đã đăng nhập có nút `Обновить статус доступа` để thử lại khi mạng chậm.
- Website `/account/` hiển thị quản lý tài khoản hoặc lời mời đăng nhập cùng email,
  không tự chuyển qua trang trung gian khi vừa mở liên kết.

## Chưa bật liên kết trong bản hiện tại

Chưa có website HTTPS chính thức hoặc entitlement được Apple cấp cho bundle ID.
Để trống `IOS_ACCOUNT_LINK_URL`; không thêm entitlement vào bản tự ký Personal Team.
Mã kiểm tra chỉ là phần triển khai, không thay thế việc xin và được Apple duyệt.
iOS 15 vẫn xem nội dung đã mua bằng tài khoản, nhưng không hiện liên kết này.

## Sau khi Apple cấp quyền

Account Holder của Apple Developer Program gửi yêu cầu External Link Account
Entitlement cho bundle ID phát hành. Chỉ cấu hình sau khi nhận xác nhận của Apple:

1. Bật quyền cho App ID và cập nhật provisioning profile.
2. Thêm vào file entitlements của target Runner, chọn file đó trong
   `CODE_SIGN_ENTITLEMENTS`:

   ```xml
   <key>com.apple.developer.storekit.external-link.account</key>
   <true/>
   ```

3. Thêm URL trang tài khoản HTTPS chính thức vào `Runner/Info.plist`:

   ```xml
   <key>SKExternalLinkAccount</key>
   <dict>
     <key>*</key>
     <string>https://YOUR_DOMAIN/account/</string>
   </dict>
   ```

   Thay `YOUR_DOMAIN` bằng tên miền thật trước build. URL tĩnh, ASCII, không query,
   thông tin đăng nhập hoặc fragment, không chuyển hướng qua trang trung gian.
   Triển khai hiện dùng cùng một URL cho tất cả storefront; không cấu hình URL
   vùng khác với URL mặc định.
4. Trong cấu hình build: `IOS_READER_MODE=true`, `ENABLE_PURCHASES=false`,
   `IOS_ACCOUNT_LINK_URL` bằng đúng URL trên. Không cung cấp IAP cùng entitlement.
5. Kiểm tra bằng bản đã ký đúng quyền: link hiện trên thiết bị được phép, bấm có
   bảng của Apple, hủy không mở web, tiếp tục mở trình duyệt mặc định, đăng nhập
   đúng tài khoản; sau thanh toán VIP được cập nhật khi quay lại app. Kiểm tra
   cả thiết bị chặn thanh toán và trường hợp không có mạng.
6. Gửi kèm ảnh giao diện, giải thích reader app và tài khoản xem thử khi nộp review.
   Việc cấp entitlement không bảo đảm App Review duyệt toàn bộ ứng dụng.

Hướng dẫn chính thức:
- https://developer.apple.com/support/reader-apps/
- https://developer.apple.com/documentation/storekit/externallinkaccount/canopen
- https://developer.apple.com/documentation/storekit/externallinkaccount/open()

## Kiểm tra local

`flutter test test/reader_account_link_test.dart` kiểm tra ẩn liên kết khi không đủ
điều kiện, URL không khớp, lỗi plugin, hủy, bấm trùng, nhãn tên miền và cập nhật
tài khoản. XCTest kiểm tra cấu hình URL native. Các test dùng kênh giả không thể
xác nhận Apple đã cấp quyền; bảng hệ thống thật phải thử sau khi có entitlement.

`cd backend && npm run test:reader-return` kiểm tra trên iOS simulator: tập đang
khóa → tài khoản thử được cấp VIP trong lúc app ở nền → quay lại app → đúng tập
đó được tải quyền và phát, số xu không đổi. Harness tạo và dọn tài khoản/phim riêng;
không gửi thanh toán tới ngân hàng. Chỉ chạy trên simulator thử nghiệm vì Flutter
thay app bằng test runner; cài lại bản app thường sau khi chạy.

Kết quả local 27/10/2026: 49 Flutter tests và 4 XCTest native qua; bài kiểm tra
reader-return trên iPhone simulator qua với phát video thực và dọn sạch fixture.
