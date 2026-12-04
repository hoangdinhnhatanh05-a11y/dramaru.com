# Nộp DramaRU lên App Store (TestFlight → duyệt → phát hành)

Bản iOS là **app "reader"**: không bán gì trong app, không có giá, xu, nút mua hay link mua.
ВИП mua trên trang web (T-Kassa), app chỉ đăng nhập bằng cùng email để xem. Đây là trường hợp
mục **3.1.3(a) Reader apps** trong App Review Guidelines.

Tài liệu đi kèm:

| File | Nội dung |
| --- | --- |
| `docs/app-store-review.md` | Tạo tài khoản demo (email + mật khẩu, có ВИП) cho người duyệt |
| `app/env/README.md` | Các biến khi build (`prod.json`) |
| `deploy/README.md` | Dựng backend trên Yandex Cloud: phải chạy xong trước khi gửi duyệt |
| `docs/legal/` | Văn bản pháp lý (tab web phụ trách): link Политика / Соглашение lấy từ đây |

> Chỗ nào ghi «cần kiểm tra lại» là thông tin về chính sách của Apple có thể đã đổi: xem lại trên
> App Store Connect lúc nộp.

---

## 0. Những gì phải có trước

- [ ] **Backend chạy thật**: `https://api.<tên miền>`, trang web `https://<tên miền>` có `/doc/consent/`,
      `/doc/privacy/`, `/doc/terms/`, `/doc/support/` và `/legal-versions.json`. Người duyệt mở app
      thì màn hình đầu tiên đọc các trang này.
- [ ] **Phim thật** trên Yandex Object Storage + CDN (`docs/video-pipeline.md`). Xóa dữ liệu mẫu
      `[Пример]` / `[Демо]` khỏi database production: các phim mẫu dùng link video nước ngoài.
- [ ] **Tài khoản demo** có ВИП (`docs/app-store-review.md`).
- [ ] **Apple Developer Program** ($99/năm). Đăng ký cá nhân bằng giấy tờ Việt Nam là được;
      tên người bán trên App Store sẽ là tên của bạn. App miễn phí, không có In-App Purchase,
      nên chỉ cần thỏa thuận *Free Apps* (không cần khai thuế / tài khoản ngân hàng cho Apple).
- [ ] **Icon thật** 1024×1024 thay `app/assets/icon/app_icon.png`, rồi
      `cd app && dart run flutter_launcher_icons`. Icon hiện tại là icon tạm.

## 1. Bundle ID và tên

Bundle ID iOS là `com.dramaru.app`, thống nhất với applicationId Android.
Giữ nguyên ID này khi tạo hồ sơ App Store Connect và tải bản build.

1. Mở `app/ios/Runner.xcworkspace` bằng Xcode → target **Runner** → **Signing & Capabilities**:
   - chọn **Team** (tài khoản Apple Developer của bạn);
   - **Bundle Identifier**: `com.dramaru.app` (Xcode tự đăng ký App ID).
2. Target **RunnerTests**: đổi tương ứng thành `com.dramaru.app.RunnerTests`.

Tên hiển thị dưới icon đã là **DramaRU** (`CFBundleDisplayName`).

Đã đặt sẵn trong project:
- **Chỉ iPhone** (`TARGETED_DEVICE_FAMILY = 1`): không cần ảnh iPad, Apple không duyệt riêng giao
  diện iPad; iPad vẫn chạy app ở chế độ iPhone.
- **Mã hóa**: `ITSAppUsesNonExemptEncryption = false` trong `Info.plist` (app chỉ dùng HTTPS của hệ
  thống), nên mỗi bản build không phải trả lời câu hỏi Export Compliance.
- iOS tối thiểu: 15.0.

## 2. Tạo app trên App Store Connect

**App Store Connect → Apps → + → New App**:

| Mục | Giá trị |
| --- | --- |
| Platforms | iOS |
| Name | `Dramaru` (hồ sơ đã tạo, Apple ID `6830851184`) |
| Primary Language | Russian |
| Bundle ID | chọn Bundle ID ở bước 1 |
| SKU | `dramaru-ios-001` (mã nội bộ, không hiện ra ngoài) |
| User Access | Full Access |

## 3. Build và tải lên

```bash
cd app
cp env/prod.example.json env/prod.json      # điền SUPABASE_URL, SUPABASE_ANON_KEY, SITE_URL
```

Kiểm tra `env/prod.json` trước khi build:
- `PAYMENT_PROVIDER` = `tkassa`, `IOS_READER_MODE` = `true`;
- với cấu hình reader mô tả trong tài liệu này: `ENABLE_DAILY_REWARDS`, `ENABLE_COIN_WALLET`,
  `ENABLE_PURCHASES` đều `false` (như mẫu `prod.example.json`);
- `IOS_ACCOUNT_LINK_URL` **để trống** khi chưa có quyền. Sau khi Apple cấp quyền, làm theo [cấu hình reader account link](ios-reader-account-link.md);
- không có `TEST_SERVICE_ROLE_KEY` hay khóa bí mật nào: file này nằm trong app, ai cũng đọc được.

Mỗi lần tải lên phải tăng số build: `version: 1.0.0+1` trong `app/pubspec.yaml`
(`1.0.0` = phiên bản, `+1` = số build; lần sau `1.0.0+2`...).

```bash
export DEVELOPER_DIR=/Volumes/MSI/Applications/Xcode.app/Contents/Developer   # Xcode trên ổ MSI
flutter build ipa --release --dart-define-from-file=env/prod.json
```

> **Lưu ý khi team chưa đăng ký UDID máy test (Cloud Managed Apple Distribution):**
> Nếu `flutter build ipa` báo thiếu iOS Development profile, build archive không ký rồi gắn sẵn
> entitlements mở rộng (`aps-environment = production`, `keychain-access-groups = <TEAM>.com.dramaru.app`)
> bằng ad-hoc `codesign` **trước** khi chạy `xcodebuild -exportArchive -allowProvisioningUpdates`.
> Nếu bỏ qua bước gắn entitlements, `exportArchive` sẽ bỏ mất `aps-environment` và APNs Remote Push sẽ
> không hoạt động trên bản phát hành. Kiểm tra lại bằng `codesign -d --entitlements :-` trên `Runner.app/Runner`
> trong file `.ipa` xuất ra.

File `.ipa` nằm ở `app/build/ios/ipa/`. Tải lên bằng app **Transporter** (Mac App Store) hoặc
Xcode → Window → Organizer → Distribute App. Sau 10–30 phút bản build hiện trong App Store Connect.

## 4. TestFlight

- **Internal Testing**: tối đa 100 người có tài khoản trong App Store Connect của bạn, không cần
  Apple duyệt, dùng được ngay khi bản build xử lý xong.
- **External Testing**: tối đa 10.000 người qua email hoặc link công khai; bản build đầu tiên cần
  Apple duyệt beta (thường 1 ngày). Điền *Beta App Description*, email phản hồi và tài khoản demo
  (giống mục 6).

Nên thử trên iPhone thật trước khi gửi duyệt:
- mở lần đầu: màn hình đồng ý, «Принять и продолжить» chỉ bấm được sau khi tick ô bắt buộc;
- phát video từ CDN Yandex trên 4G và Wi-Fi ở Nga;
- tập bị khóa hiện «Эта серия доступна с ВИП‑доступом», không có giá hay link mua;
- mua ВИП trên trang web bằng cùng email → đăng nhập trong app → tập mở khóa;
- phim 18+: không có ở đâu trên iPhone (không có công tắc «Показывать сериалы 18+», không có trong tìm kiếm,
  «Мой список», «Продолжить», mùa phim); mở bằng cách khác thì báo «Этот сериал недоступен в приложении»;
- tab hồ sơ → «Удалить аккаунт»: hiện thông báo «Аккаунт будет удалён», rồi bấm «Отменить удаление».

## 5. Thông tin trang App Store (cập nhật 1.1.0 — 04/12/2026)

**Bản tiếng Nga (`ru`, Primary):**
- **Name** (`30/30`): `DramaRU: Сериалы, дорамы, кино`
- **Subtitle** (`27/30`): `Короткие дорамы и мини-кино`
- **Keywords** (`99/100`):
  ```
  фильмы,онлайн,вертикальные,романтика,мелодрама,триллер,серии,драма,новеллы,смотреть,рилс,озвучка,hd
  ```

**Bản tiếng Anh (`en-GB`, cross-localization cho App Store Nga):**
- **Name** (`29/30`): `DramaRU - Stream Drama & Film`
- **Subtitle** (`27/30`): `Watch Vertical Short Series`
- **Keywords** (`99/100`):
  ```
  movies,short,vertical,series,episodes,romance,thriller,melodrama,reels,binge,shows,novels,online,hd
  ```
- **Support URL**: `https://dramaru.com/doc/support/` · **Privacy Policy URL**: `https://dramaru.com/doc/privacy/`
- **Tên hiển thị dưới icon (`CFBundleDisplayName`)**: giữ ngắn `DramaRU`.

**Promotional Text** (≤ 170 ký tự, sửa bất cứ lúc nào không cần duyệt):
```
Короткие сериалы в вертикальном формате: серии по 1–2 минуты, новые истории каждую неделю.
```

**Description** (≤ 4000 ký tự):
```
DramaRU — короткие сериалы, снятые для экрана телефона. Каждая серия длится одну-две минуты,
следующая начинается сама — смотрите в дороге, в очереди или перед сном.

• Вертикальный формат: держите телефон как обычно.
• Лента «Рекомендации»: листайте первые серии и выбирайте, что смотреть.
• «Мой список» и «Продолжить просмотр»: приложение помнит серию и момент, где вы остановились.
• Сериалы с несколькими сезонами: переход к следующему сезону одним нажатием.
• Поиск по названию.

Первые серии каждого сериала бесплатны. Остальные серии доступны с ВИП-доступом,
который оформляется в вашем аккаунте DramaRU.

Сервис предназначен для зрителей старше 16 лет.
```

Không ghi giá, tên trang web hay cách mua trong mô tả (cùng lý do như trong app: 3.1.3(a)).

*(Quy tắc Keywords: ≤ 100 ký tự, phân cách bằng dấu phẩy, không dấu cách thừa — xem bộ từ khóa `ru` và `en-GB` hiện hành ở đầu mục 5.)*

| Mục | Giá trị |
| --- | --- |
| Category | Primary: **Entertainment**; Secondary: Photo & Video (tùy chọn) |
| Support URL | `https://<tên miền>/doc/support/` |
| Marketing URL | `https://<tên miền>/` (tùy chọn) |
| Privacy Policy URL | `https://<tên miền>/doc/privacy/` |
| Copyright | `2026 <họ tên trên ИП của bạn>` |

**Ảnh màn hình**: bắt buộc bộ ảnh iPhone **6.9 inch** (1320×2868); App Store tự thu nhỏ cho các
máy nhỏ hơn. Bộ ảnh nháp đúng cỡ này ở `screenshots/ru-6.9/` (máy ảo iPhone 18 Pro Max, giờ 9:41,
pin đầy), nhưng đang dùng phim **«[Демо]»** của máy local: chụp lại bằng phim thật trước khi nộp.
Cách chụp lại: bật máy ảo iPhone 18 Pro Max, chạy `integration_test/screenshots_walkthrough.dart`
với `-d "iPhone 18 Pro Max"` và `--dart-define=IOS_READER_MODE=true`, chụp mỗi lần log in ra
`SHOT:<tên>` (`xcrun simctl io <máy> screenshot <file>.png`). Không có ảnh nào được cho thấy giá
hay nút mua. Nên dùng 5–6 ảnh: 01-home, 02-feed, 03-player, 05-my-list, 07-search (ảnh màn hình
đồng ý và thông báo ВИП không cần đưa lên).

## 6. App Review Information

- **Sign-in required**: tick; user name / password của tài khoản demo (`docs/app-store-review.md`).
- **Contact Information**: họ tên, số điện thoại, email của bạn (Apple gọi/viết khi có vấn đề).
- **Notes** (tiếng Anh):

```
DramaRU is a reader app for short vertical dramas (Guideline 3.1.3(a)). The iOS app sells nothing:
there are no in-app purchases, prices or links to purchase anywhere in the app. Viewers who already
have access ("ВИП-доступ", Russian for VIP access) sign in with the same account to watch every episode.

First launch: a consent screen required by Russian personal data law (152-FZ) is shown before
the guest account is created. Tick the first checkbox, then tap "Принять и продолжить" (Accept and continue).

Sign in to the demo account: Profile tab → "Войти" (Sign in) → "Войти с паролем" (Sign in with password),
then the user name and password above. The demo account has active access, so every episode plays.

Account deletion: Profile tab → scroll down → "Удалить аккаунт" (Delete account) → confirm.
This files a deletion request; our team completes it within 30 days, and the profile shows the
deadline with a "Отменить удаление" (Cancel deletion) button until then. Payment records are kept
as Russian accounting law requires.
The iOS app never lists or plays titles rated 18+ (the app is rated 16+).
```

Sửa tên nút trong ghi chú cho khớp với bản build gửi duyệt nếu chữ trong app đổi.

## 7. App Privacy (Nutrition Label)

**App Store Connect → App Privacy → Get Started**. Trả lời theo dữ liệu app thực sự thu
(kiểm tra lại với luật sư cùng lúc với `docs/legal/`):

| Loại dữ liệu (Apple) | Thu? | Dùng để | Gắn với người dùng | Theo dõi (tracking) |
| --- | --- | --- | --- | --- |
| Contact Info → Email Address | Có (khi lưu tài khoản / đăng nhập) | App Functionality | Có | Không |
| Identifiers → User ID | Có (mã tài khoản khách) | App Functionality | Có | Không |
| Usage Data → Product Interaction | Có (lịch sử xem, tập và giây đang xem, «Мой список») | App Functionality | Có | Không |
| User Content → Other User Content | Có (mô tả báo lỗi tập phim gửi riêng cho hỗ trợ) | App Functionality | Có | Không |
| Purchases → Purchase History | Có (ВИП mua trên web gắn với tài khoản, app đọc hạn ВИП) | App Functionality | Có | Không |
| Diagnostics, Location, Contacts, Photos, Health, Financial Info... | Không | | | |

- Nhật ký đồng ý (152-ФЗ) lưu IP và User-Agent làm bằng chứng; Apple không có mục riêng cho việc này
  (IP chỉ phải khai khi dùng để suy ra vị trí) — hỏi luật sư có cần ghi thêm vào Политика không.
- **Tracking: No**. App không có SDK quảng cáo, phân tích hay theo dõi của bên thứ ba.
- File khai báo quyền riêng tư của app: `app/ios/Runner/PrivacyInfo.xcprivacy` (từ 1.0.3 (10)). Nó khai
  lý do dùng các API Apple yêu cầu (UserDefaults `CA92.1`, dấu thời gian file `C617.1`, do plugin
  shared_preferences và package_info_plus dùng) và `NSPrivacyTracking = false`. Dữ liệu thu thập khai ở
  bảng trên trong App Store Connect. Thêm plugin mới thì kiểm tra lại bằng
  `nm -u Runner.app/Runner | grep -E "NSFileCreationDate|NSUserDefaults|systemUptime|NSFileSystemFreeSize"`.
- Điền **Privacy Policy URL** giống mục 5.

## 8. Age Rating, quyền nội dung, quốc gia

- **Age Rating: 16+** (chủ dự án chọn 11/11/2026). Bản iOS không bao giờ hiện hay phát phim
  `age_rating = 18` (`adultContentAvailable` trong `app/lib/src/config.dart`): không công tắc 18+,
  không xin `p_include_adult`, lọc «Мой список»/«Продолжить»/mùa phim, chặn trình phát. Trả lời bảng câu hỏi
  theo phim 16+ nặng nhất trong catalog. Không đăng phim nội dung 18+ mà gắn nhãn 16: nhãn trên iOS
  dựa vào `age_rating`. Android và web vẫn có 18+ sau khi hỏi tuổi; khai IARC của Play theo nội dung thật.
- **Content Rights**: "Yes, it contains third-party content… and I have the rights": các phim do bạn
  tạo bằng AI; nhạc, giọng đọc và hình ảnh dùng trong phim cũng phải có giấy phép. Giữ giấy tờ
  chứng minh để gửi khi Apple hỏi.
- **Pricing and Availability**: Free. Quốc gia: **Russia** (thêm Kazakhstan, Belarus... nếu muốn).
  Theo nghiên cứu trước đây, App Store Nga vẫn phân phối app miễn phí, chỉ thanh toán qua Apple bị tắt
  từ 01.04.2026 — kiểm tra lại lúc nộp.

## 9. Gửi duyệt

Version → chọn build → **Add for Review** → **Submit**. Thường có kết quả trong 1–2 ngày.

Các lý do bị từ chối hay gặp và cách tránh:

| Guideline | Nguy cơ | Đã làm / cần làm |
| --- | --- | --- |
| 3.1.1 / 3.1.3 | Nhắc tới mua bán hoặc dẫn ra trang mua | Bản iOS không có giá, xu, nút hay link mua; mô tả và ảnh cũng không được có |
| 2.1 | Người duyệt không vào được nội dung | Tài khoản demo có ВИП; backend và CDN phải chạy được từ ngoài nước Nga (người duyệt ở Mỹ) |
| 5.1.1(v) | Thiếu xóa tài khoản | Tab hồ sơ → «Удалить аккаунт» (yêu cầu xóa trong 30 ngày, hủy được). Yêu cầu từ tài khoản demo: chỉ hủy, không xóa |
| 5.1.1 | Bắt đăng ký mới cho xem | App vào thẳng bằng tài khoản khách, chỉ cần đồng ý xử lý dữ liệu |
| 4.2 | App quá đơn giản | Nhiều phim thật, đủ tập, ảnh bìa thật khi gửi duyệt |
| 1.1 | Nội dung nhạy cảm | Nhãn tuổi trung thực và kiểm duyệt phim; chức năng bình luận đã được gỡ |

**Chú ý mục 2.1**: người duyệt của Apple ở ngoài nước Nga. Nếu máy chủ hay CDN chặn IP nước ngoài
thì app trắng màn hình và bị từ chối. Thử mở `https://api.<tên miền>` và một link video qua VPN
đặt ở Mỹ trước khi gửi.

## 10. Sau khi được duyệt

- Đổi mật khẩu tài khoản demo (`docs/app-store-review.md`, mục 4).
- Mỗi bản cập nhật: tăng `version` trong `pubspec.yaml`, build, tải lên, chọn build mới trong
  phiên bản mới và gửi duyệt lại.
- Khi Apple cấp **External Link Account Entitlement** (nếu xin): cấu hình entitlement, URL HTTPS và provisioning profile theo
  [hướng dẫn](ios-reader-account-link.md) rồi mới đặt `IOS_ACCOUNT_LINK_URL`.
