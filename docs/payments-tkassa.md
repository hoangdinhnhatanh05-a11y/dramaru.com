# Nhận tiền bằng rúp qua T-Bank (T-Kassa)

Tài liệu này dành cho chủ app (ИП, tài khoản T-Bank), làm lần lượt từ trên xuống.
Phần 1 đến 6 chỉ làm một lần. Phần 7 đến 9 dùng khi vận hành.

## Bản DEMO đang thử với DramaRU

Terminal DEMO được lưu riêng trong `backend/supabase/functions/.env.tkassa-demo`
(bỏ qua trong Git, quyền file 0600). Không sao chép khóa vào app hoặc gửi qua chat.
Terminal DEMO có thể dùng gateway chính `https://securepay.tinkoff.ru`; môi trường
thanh toán vẫn được ghi là `Test` theo terminal DEMO, không chỉ theo tên máy chủ.

```bash
cd backend
npm run payments:demo:probe
npm run functions:demo
# Ở terminal khác, sau khi functions:demo đã sẵn sàng:
npm run payments:demo:app-probe
```

- `payments:demo:probe` kiểm tra `CheckOrder → Init → GetState → Cancel → GetState`
  với một phiên DEMO chưa thanh toán. Không nhập thẻ, không trừ tiền, không cộng
  xu/VIP; chỉ hủy phiên do chính lần kiểm tra tạo và còn ở trạng thái chưa thanh toán.
- `functions:demo` giữ cấu hình upload local, thay phần ngân hàng bằng terminal DEMO.
  `TKASSA_DEV_AUTOCONFIRM=false` và `IAP_ALLOW_UNVERIFIED=false` là bắt buộc.
- `payments:demo:app-probe` tạo tài khoản/gói tạm trên backend local, gọi đúng API
  `tkassa-init` của app, xác nhận đơn đang chờ không được cộng xu, hủy phiên DEMO
  chưa thanh toán rồi kiểm tra `GetState` cập nhật đơn thành `canceled`. Tự dọn dữ
  liệu thử sau khi ngân hàng xác nhận hủy.
- Khi chưa có API HTTPS công khai, dùng `TKASSA_DEMO_POLL_ONLY=true`. App/web hỏi
  `GetState` và chỉ nhận quyền lợi khi T-Bank trả `CONFIRMED`, đúng terminal,
  PaymentId, OrderId và số tiền. Nếu app/trang thanh toán đã đóng, phải kiểm tra
  đơn lại để cập nhật; đây không thay thế webhook trên bản nhận tiền thật.
- Không thay đổi NotificationURL của terminal dùng chung trong T-Business. Khi có
  API riêng của DramaRU, truyền `TKASSA_NOTIFY_URL` trong từng Init của DramaRU.
- URL quay về trong cấu hình DEMO hiện dành cho website local trên Mac. Khi thử
  ngoài mạng local hoặc phát hành, thay bằng website HTTPS tương ứng.

API Init thực tế trả trang thanh toán tại `pay.tbank-online.com`; host chính xác
này được cho phép cùng các host T-Bank/Tinkoff, không cho phép tên miền nhìn tương tự.

Kiểm thử xử lý tiền nội bộ (chạy Edge Functions với `.env.local` giả lập, không gọi ngân hàng):

```bash
npm run functions
npm run test:payments
```

Kiểm tra chữ ký theo vector chính thức, trạng thái AUTHORIZED/CONFIRMED, thông báo
trùng đồng thời, sai số tiền/PaymentId/terminal, quyền sở hữu đơn, hoàn tiền đến
trước xác nhận và tài khoản đã xóa. Sản phẩm/đơn/tài khoản thử được xóa sau kiểm tra.
Giá, số xu và số ngày VIP được chốt trong đơn; thay danh mục khi đơn đang chờ không
thay đổi quyền lợi đã đặt mua. Hoàn tiền vẫn được đối soát thủ công như mục 8.

Apple và Google không nhận thanh toán của người dùng ở Nga, nên app bán gói xu và vé VIP bằng
**интернет-эквайринг của T-Bank** (T-Kassa): người dùng Android (và sau này trang web) bấm mua,
app mở trang thanh toán của T-Bank (thẻ, СБП, T-Pay...), tiền về tài khoản ИП, hóa đơn điện tử
54-ФЗ được gửi tới email (đã xác nhận, cũng là email đăng nhập) của người mua.

**iOS ở chế độ "reader":** trong app iPhone không có nút mua, không có link hay lời mời mua ở nơi khác
(quy định App Store). Người dùng iPhone chỉ dùng xu / VIP đã mua ở nơi khác bằng cùng tài khoản.

## Tiền đi qua những đâu

```
app (Android)                 Supabase (máy chủ của bạn)                         T-Bank
bấm "Купить 300 монет" ─────► tkassa-init
                               ├─ create_payment_order(): giá, quyền mua ──┐
                               └─ Init (có chữ ký Token + чек 54-ФЗ) ──────┼──► tạo PaymentId,
mở PaymentURL  ◄────────────── trả { orderId, paymentUrl }                │    trang thanh toán
người dùng trả tiền ───────────────────────────────────────────────────────┼──► CONFIRMED
                               tkassa-notify ◄─────────────────────────────┼─── thông báo (có Token)
                               ├─ kiểm tra Token + TerminalKey             │
                               └─ confirm_payment_order(): +xu / +VIP ─────┘    trả "OK"
app hỏi get_payment_order() ─► "paid", số xu mới, hạn VIP mới
```

- **Giá và việc cộng xu chỉ nằm trên máy chủ.** App không gửi giá lên. Thông báo của T-Bank chỉ được tin
  khi Token đúng (tính bằng mật khẩu terminal), đúng TerminalKey và đúng số tiền của đơn.
- **Mỗi thanh toán chỉ cộng một lần**, dù T-Bank gửi lại thông báo bao nhiêu lần
  (khóa `('tkassa', PaymentId)` trong bảng `purchases`).
- Gói VIP bán qua T-Kassa là **vé theo ngày, không tự gia hạn**: mua VIP tháng = cộng thêm 30 ngày vào hạn hiện tại.

Tài liệu chính thức của T-Bank: <https://developer.tbank.ru/eacq/intro/> (API, thông báo, chữ ký Token,
môi trường thử). Bản OpenAPI đầy đủ: <https://developer.tbank.ru/schemas/eacq/openapi.yaml>.

---

## 1. Mở интернет-эквайринг

1. Trong Т‑Бизнес (ứng dụng / trang của T-Bank cho ИП) mở **Интернет-эквайринг** và gửi yêu cầu kết nối.
2. Ngân hàng sẽ hỏi về nơi bán hàng (trang web và/hoặc ứng dụng) và kiểm tra nó. Hãy chuẩn bị sẵn
   một trang web đơn giản có:
   - mô tả dịch vụ (xem phim ngắn, mua xu để mở tập, vé VIP) và **giá bằng rúp**;
   - **публичная оферта** (điều kiện dịch vụ), cách thanh toán, cách hoàn tiền;
   - **политика обработки персональных данных** (152-ФЗ);
   - tên ИП, ИНН, ОГРНИП, email / điện thoại liên hệ.
   Danh sách chính xác do T-Bank đưa ra khi xét hồ sơ, hãy làm theo yêu cầu của họ.
3. Chọn cách kết nối **"Через API"** / **"Платежная форма банка"** (app mở trang thanh toán của ngân hàng,
   app không bao giờ tự nhận số thẻ).

## 2. Lấy TerminalKey và mật khẩu, cài terminal

Sau khi được duyệt, trong **Интернет-эквайринг → Магазины → Терминалы** có hai terminal:

| Terminal | Dùng để | Biến môi trường |
|---|---|---|
| Тестовый (đuôi `DEMO`) | thử với thẻ thử, không mất tiền thật | `TKASSA_TERMINAL_KEY`, `TKASSA_PASSWORD`, `TKASSA_API_URL=https://rest-api-test.tinkoff.ru` |
| Рабочий | nhận tiền thật | `TKASSA_TERMINAL_KEY`, `TKASSA_PASSWORD`, `TKASSA_API_URL=https://securepay.tinkoff.ru` |

`TKASSA_CHECKOUT_ENABLED` quyết định có tạo đơn mới không, **mặc định là tạm dừng**:

| Giá trị | Ý nghĩa |
|---|---|
| để trống, `false`, giá trị khác | tạm dừng: `tkassa-init` trả `503 CHECKOUT_PAUSED`; đơn cũ vẫn được kiểm tra và cộng khi T-Bank báo |
| `demo` | thử: chỉ nhận terminal `DEMO` hoặc bộ giá trị chạy thử trên máy. VIP/xu vẫn được cộng thật trong DB đó |
| `true` | bán thật: chỉ nhận terminal рабочий (không đuôi `DEMO`, API `securepay.tinkoff.ru`) |

Cấu hình lệch (ví dụ `true` + terminal `DEMO`) thì người mua thấy «tạm dừng», log của `tkassa-init` ghi
lý do, và `deploy/scripts/deploy-functions.sh` từ chối deploy. Lý do (PAY-3): bán thật bằng terminal
`DEMO` thì ai có thẻ thử công khai cũng nhận VIP/xu thật.

Bấm **Настроить** ở từng terminal và kiểm tra:

- **Тип оплаты: одностадийная** (trừ tiền ngay). Function cũng gửi `PayType=O`, và chỉ cộng xu khi
  T-Bank báo `CONFIRMED`.
- **Уведомления: по HTTP(S)**, địa chỉ:
  `https://<tên miền API của bạn>/functions/v1/tkassa-notify` (HTTPS, cổng 443).
  Function cũng gửi địa chỉ này trong mỗi lệnh Init (`TKASSA_NOTIFY_URL`), nên hai chỗ nên giống nhau.
- **SuccessURL / FailURL**: trang người dùng quay về sau khi trả tiền, trên trang web bán VIP (`web/`).
  Đặt trong `TKASSA_SUCCESS_URL` / `TKASSA_FAIL_URL`; chữ `{orderId}` được thay bằng mã đơn:
  `https://<tên miền>/pay/success/?order={orderId}` và `https://<tên miền>/pay/fail/?order={orderId}`.
  Hai trang này chỉ **đọc** trạng thái đơn từ máy chủ (`get_payment_order`, và nhờ `tkassa-init`
  hỏi T-Bank nếu thông báo về chậm); việc T-Bank chuyển người mua về không tự bật được VIP.

**Mật khẩu terminal là bí mật**: ai có nó có thể giả thông báo "đã trả tiền". Chỉ đặt trong biến môi
trường của máy chủ, không gửi qua chat, không đưa vào app, không commit lên git.

## 3. Hóa đơn điện tử 54-ФЗ (онлайн-касса)

ИП nhận tiền online phải xuất чек qua онлайн-касса. Cách dễ nhất là dùng kassa đối tác của T-Bank:

1. Trong **Интернет-эквайринг → Онлайн-касса** chọn một kassa (ví dụ **Чеки Т‑Бизнес**, АТОЛ Онлайн,
   CloudKassir...) và nối với **cả hai** terminal. Danh sách kassa:
   <https://developer.tbank.ru/eacq/scenarios/fiscalization/>
2. Ghi lại **phiên bản ФФД** của kassa (1.05 hoặc 1.2) → `TKASSA_FFD_VERSION`.
3. Hỏi kế toán và đặt:
   - `TKASSA_TAXATION` — hệ thống thuế của ИП: `usn_income` (УСН доходы, mặc định), `usn_income_outcome`,
     `osn`, `patent`, `esn`;
   - `TKASSA_TAX` — VAT của dòng hàng: `none` (mặc định, không VAT) hoặc `vat5`, `vat7`, `vat22`...
     nếu ИП phải nộp VAT;
   - `TKASSA_PAYMENT_OBJECT` — признак предмета расчета, mặc định `service` (услуга).

Mỗi đơn có một dòng hàng: tên gói (`300 монет`, `VIP на месяц`), giá, số lượng 1, `PaymentMethod=full_payment`.
Чек được gửi tới email đã xác nhận của người mua (email đăng nhập, `Receipt.Email`).
Vì vậy **chỉ tài khoản đã lưu** (gắn email bằng mã 6 số) mới mua được; tài khoản ẩn danh
nhận lỗi `ACCOUNT_REQUIRED` và app / trang web sẽ mời người dùng lưu tài khoản trước.

Nếu tạm thời chưa nối kassa, đặt `TKASSA_SEND_RECEIPT=false` (khi đã nối kassa thì Receipt là bắt buộc).

## 4. Môi trường thử của T-Bank

Môi trường thử (`https://rest-api-test.tinkoff.ru`) dùng terminal `DEMO` của chính bạn và **chỉ nhận
yêu cầu từ IP đã đăng ký**. Gửi vào chat hỗ trợ trong Т‑Бизнес:

- ИНН và tên ИП;
- IP công khai của máy chủ (VM Yandex Cloud) — nơi Edge Function gọi T-Bank;
- địa chỉ thử cần mở: `rest-api-test.tinkoff.ru`.

Thẻ thử (hạn bất kỳ, ví dụ `12/30`, CVV `123`), theo <https://developer.tbank.ru/eacq/intro/errors/test>:

| Thẻ | Kết quả |
|---|---|
| `2200 7702 3909 7761` | trả thành công, không 3DS |
| `2201 3820 0000 0013` | thành công, 3DS 2.0 không cần mật khẩu |
| `2201 3820 0000 0047` | thành công, 3DS 2.0 có màn hình mật khẩu (mật khẩu `1qwezxc`) |
| `2201 3820 0000 0831` | lỗi: không đủ tiền |
| `2201 3820 0000 0021` | lỗi khi trừ tiền |

Cách kiểm tra một vòng đầy đủ trên máy chủ thử: đặt biến cho terminal `DEMO` và
`TKASSA_CHECKOUT_ENABLED=demo`, mua một gói trong app
Android, trả bằng thẻ `2200 7702 3909 7761`, rồi xem bảng `payment_orders` trong Studio: đơn phải
chuyển `pending` → `paid` và số xu của người dùng tăng đúng một lần.

## 5. Chứng chỉ TLS của Минцифры (bắt buộc)

API của T-Bank (`securepay.tinkoff.ru`, `rest-api-test.tinkoff.ru`) đã chuyển sang chứng chỉ của
**Национальный удостоверяющий центр Минцифры** (Russian Trusted Root CA). Deno/Edge Functions không
tin sẵn chứng chỉ này: thiếu bước này mọi lệnh gọi T-Bank báo
`invalid peer certificate: UnknownIssuer`. Hướng dẫn của T-Bank:
<https://developer.tbank.ru/eacq/intro/certificates/migration-russian-trusted-ca>

Tải hai chứng chỉ từ Госуслуги (<https://www.gosuslugi.ru/crt>) và tạo giá trị cho biến môi trường:

```bash
curl -sSO https://gu-st.ru/content/Other/doc/russian_trusted_root_ca.cer
curl -sSO https://gu-st.ru/content/Other/doc/russian_trusted_sub_ca.cer
for f in russian_trusted_root_ca russian_trusted_sub_ca; do
  openssl x509 -in $f.cer -out $f.pem 2>/dev/null || openssl x509 -inform DER -in $f.cer -out $f.pem
  openssl x509 -in $f.pem -noout -subject -fingerprint -sha256
done
```

So vân tay SHA-256 với giá trị dưới đây trước khi dùng (đã kiểm tra ngày 23.10.2026):

- Root CA: `D2:6D:2D:02:31:B7:C3:9F:92:CC:73:85:12:BA:54:10:35:19:E4:40:5D:68:B5:BD:70:3E:97:88:CA:8E:CF:31`
- Sub CA:  `BB:BD:E2:10:3E:79:0B:99:9E:C6:2B:D0:3C:F6:25:A5:A2:E7:C3:16:E1:0A:FE:6A:49:0E:ED:EA:D8:B3:FD:9B`

Gộp thành một dòng (xuống dòng viết thành `\n`) và đặt vào biến `TKASSA_CA_CERTS`:

```bash
echo "TKASSA_CA_CERTS=\"$(awk 'NF {sub(/\r/, ""); printf "%s\\n", $0}' russian_trusted_root_ca.pem russian_trusted_sub_ca.pem)\""
```

Chứng chỉ này chỉ được dùng cho các lệnh gọi tới T-Bank, không ảnh hưởng tới phần còn lại của máy chủ.

## 6. Đưa lên máy chủ tự host (Docker, Yandex Cloud)

1. **Database:** migration `backend/supabase/migrations/20261024000200_tkassa_payments.sql` (bảng
   `payment_orders`, cột `store_products.price_rub_kopecks`, các hàm thanh toán) được áp dụng cùng các
   migration khác.
2. **Code:** chép thư mục `backend/supabase/functions/_shared`, `tkassa-init`, `tkassa-notify` vào
   `volumes/functions/` của máy chủ (cạnh `main`).
3. **Biến môi trường:** thêm vào service `functions` trong `docker-compose.yml` (giá trị để trong file
   `.env` của máy chủ, danh sách đầy đủ và giải thích: `backend/supabase/functions/env.tkassa.example`):

   ```yaml
   functions:
     environment:
       TKASSA_TERMINAL_KEY: ${TKASSA_TERMINAL_KEY}
       TKASSA_PASSWORD: ${TKASSA_PASSWORD}
       TKASSA_API_URL: ${TKASSA_API_URL}
       TKASSA_NOTIFY_URL: ${TKASSA_NOTIFY_URL}
       TKASSA_SUCCESS_URL: ${TKASSA_SUCCESS_URL}
       TKASSA_FAIL_URL: ${TKASSA_FAIL_URL}
       TKASSA_TAXATION: ${TKASSA_TAXATION}
       TKASSA_TAX: ${TKASSA_TAX}
       TKASSA_FFD_VERSION: ${TKASSA_FFD_VERSION}
       TKASSA_SEND_RECEIPT: ${TKASSA_SEND_RECEIPT}
       TKASSA_CA_CERTS: ${TKASSA_CA_CERTS}
   ```

   **Không** đặt `TKASSA_DEV_AUTOCONFIRM` trên máy chủ.
4. **Cho T-Bank gọi `tkassa-notify` không cần JWT.** Bản tự host kiểm tra JWT cho mọi function trong
   `volumes/functions/main/index.ts` khi `FUNCTIONS_VERIFY_JWT=true`. T-Bank không có JWT, nên thêm
   ngoại lệ cho riêng function này (function tự kiểm tra Token của T-Bank):

   ```ts
   // volumes/functions/main/index.ts
   const PUBLIC_FUNCTIONS = ['tkassa-notify'];   // gọi từ bên ngoài, tự kiểm tra chữ ký
   ...
   const service_name = new URL(req.url).pathname.split('/')[1];
   if (req.method !== 'OPTIONS' && VERIFY_JWT && !PUBLIC_FUNCTIONS.includes(service_name)) {
     // ... đoạn kiểm tra JWT có sẵn
   }
   ```

   (Hoặc đặt `FUNCTIONS_VERIFY_JWT=false`: `iap-verify` và `tkassa-init` vẫn tự kiểm tra người dùng,
   nhưng mọi function thêm sau này cũng sẽ không còn lớp kiểm tra chung.)
5. **Kiểm tra từ ngoài vào:** gửi một thông báo giả không có chữ ký, phải nhận `403 INVALID_TOKEN`
   từ function (không phải `401` của Kong hay của `main`):

   ```bash
   curl -i -X POST https://<tên miền API>/functions/v1/tkassa-notify \
     -H 'Content-Type: application/json' -d '{"TerminalKey":"x","Token":"y"}'
   ```

   Nếu máy chủ có tường lửa chặn theo IP, mở cổng 443 cho các mạng của T-Bank
   (danh sách trong <https://developer.tbank.ru/eacq/intro/developer/notification/>).

## 7. Đặt giá

Giá bán bằng rúp nằm ở cột `price_rub_kopecks` của bảng `store_products` (Studio → Table Editor),
tính bằng **kopeck**: 99 ₽ = `9900`, 1 190 ₽ = `119000`. Đổi giá không cần cập nhật app; đơn đã tạo
giữ giá cũ. Giá trong migration chỉ là **giá tạm**:

| Gói | Giá tạm | Gói | Giá tạm |
|---|---|---|---|
| `coins_100` (100 монет) | 99 ₽ | `vip_week` (7 ngày) | 199 ₽ |
| `coins_300` (+30) | 279 ₽ | `vip_month` (30 ngày) | 499 ₽ |
| `coins_600` (+90) | 499 ₽ | `vip_year` (365 ngày) | 2 990 ₽ |
| `coins_1500` (+300) | 1 190 ₽ | | |

Khi đổi giá nhớ sửa luôn `price_label` (chữ hiển thị dự phòng, ví dụ `499 ₽`). Để trống
`price_rub_kopecks` = gói đó không bán bằng rúp. `is_active = false` = ẩn gói.

Tên và mô tả gói (`title`, `description`) phải bằng **tiếng Nga** (luật bảo vệ người tiêu dùng, sửa
đổi 168-ФЗ từ 01.03.2026): viết «ВИП», không viết "VIP". `title` cũng là dòng hàng trên hóa đơn 54-ФЗ.

**Không bật** trong cài đặt T-Kassa và không thêm vào code:
- thanh toán định kỳ (`Recurrent`, `RebillId`) và lưu thẻ: sẽ thành hợp đồng đăng ký, phải theo
  luật 376-ФЗ về tự gia hạn. Gói ВИП hiện là vé dùng một lần 7/30/365 ngày, không tự gia hạn;
- «Долями» (trả góp) với giá khác giá thường (luật bảo vệ người tiêu dùng, điều 16.1 khoản 4.1).

## 8. Theo dõi đơn và xử lý sự cố

Bảng `payment_orders` (Studio), cột `status`:

| status | Nghĩa | Cần làm |
|---|---|---|
| `new` | vừa tạo, chưa có link thanh toán | không (nếu Init lỗi, xem `raw`) |
| `pending` | đã có link, người dùng chưa trả xong | không |
| `paid` | T-Bank báo `CONFIRMED`, đã cộng xu / VIP | không |
| `failed` | bị từ chối, hết hạn link, Init lỗi | không |
| `canceled` | đơn bị hủy trước khi trừ tiền | không |
| `refunded` | đã hoàn tiền trong Т‑Бизнес | xem bên dưới |
| `review` | **tiền đã trừ nhưng số tiền / PaymentId không khớp đơn** | kiểm tra tay, xem `raw.review` |

- **Thông báo không tới** (máy chủ tạm lỗi): T-Bank gửi lại mỗi giờ trong 24 giờ, rồi mỗi ngày trong một
  tháng, cho tới khi nhận được `OK`. App cũng có thể nhờ máy chủ hỏi T-Bank (`GetState`) bằng
  `tkassa-init` với `{ "action": "check", "orderId": ... }`.
- **Hoàn tiền** làm trong Т‑Бизнес (Операции → chọn đơn → Возврат). Máy chủ ghi `refunded` nhưng
  **không tự trừ xu / VIP** (người dùng có thể đã tiêu xu). Nếu cần thu hồi, sửa tay `profiles.coins`
  hoặc `profiles.vip_until` và ghi một dòng âm vào `coin_transactions` để sổ sách khớp.
- **Đơn `review`:** so `amount_kopecks` và `provider_payment_id` của đơn với số tiền và PaymentId trong
  thông báo (`raw.review`), đối chiếu với Т‑Бизнес → Операции. Nếu xác định người dùng đã trả đủ, chạy
  trong SQL Editor (cộng xu / VIP đúng một lần):
  `select public.confirm_payment_order('<order id>', '<provider_payment_id của đơn>', <amount_kopecks của đơn>, 'Production', null);`
- Các lỗi `tkassa-init` trả cho app: `ACCOUNT_REQUIRED` (tài khoản ẩn danh), `CONTACT_REQUIRED` (chưa có
  email đã xác nhận), `PRODUCT_NOT_FOUND`, `TOO_MANY_ORDERS` (quá 10 đơn / 10 phút),
  `TKASSA_INIT_FAILED` (T-Bank từ chối, chi tiết trong log và `payment_orders.raw`),
  `TKASSA_NOT_CONFIGURED` (thiếu biến môi trường).

## 9. Chạy thử trên máy (không cần T-Bank)

Thêm vào `backend/supabase/functions/.env.local`:

```
TKASSA_DEV_AUTOCONFIRM=true
TKASSA_API_URL=https://rest-api-test.tinkoff.ru
TKASSA_TERMINAL_KEY=LocalTestDEMO
TKASSA_PASSWORD=local-test-password
```

rồi chạy lại `npm run functions`. Khi đó bấm mua trong app sẽ thành công ngay (không mở trang
T-Bank, `paymentUrl = null`), đơn đi qua đúng `confirm_payment_order()` như khi T-Bank báo thật.
`tkassa-notify` dùng `local-test-password` để kiểm tra chữ ký, nên có thể giả thông báo bằng curl
(lệnh mẫu trong ghi chú tích hợp). Chế độ này chỉ được chấp nhận với đúng
`LocalTestDEMO` / `local-test-password` và API `rest-api-test`; terminal DEMO thật
vẫn phải gọi ngân hàng và nhận trạng thái thanh toán từ đó.

## Trước khi mở bán, kiểm tra

- [ ] Terminal рабочий: одностадийная, уведомления HTTP(S) trỏ đúng `tkassa-notify`.
- [ ] `TKASSA_CHECKOUT_ENABLED=true` cùng terminal рабочий (với terminal `DEMO` thì deploy bị từ chối).
- [ ] Онлайн-касса đã nối, `TKASSA_FFD_VERSION`, `TKASSA_TAXATION`, `TKASSA_TAX` đúng theo kế toán.
- [ ] `TKASSA_CA_CERTS` đã đặt, và `TKASSA_DEV_AUTOCONFIRM` **không** có trên máy chủ.
- [ ] `curl` giả thông báo ở mục 6 trả `403 INVALID_TOKEN`.
- [ ] Đã mua thử một lần bằng terminal `DEMO` + thẻ thử, đơn `paid`, xu tăng đúng một lần, чек tới email.
- [ ] Giá thật đã nhập vào `price_rub_kopecks` và `price_label`.
- [ ] Bản iOS không có nút mua, link hay chữ mời mua ở nơi khác.
