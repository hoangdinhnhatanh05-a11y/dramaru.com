# Bộ tài liệu pháp lý tiếng Nga

## Trạng thái hiện tại — 04.11.2026

Năm tài liệu trong `ru/` đã được đối chiếu với chức năng hiện tại của DramaRU, không còn nhãn
bản nháp hay câu hỏi nội bộ trong nội dung công khai. Email: `vietaifuture@gmail.com`.
Website có hướng dẫn yêu cầu xóa
tài khoản tại `/doc/support/#delete-account` và `/support/#delete-account`.
Chủ dự án xác nhận hạ tầng dùng Yandex, đồng thời yêu cầu để thông tin cá nhân/pháp nhân
điền sau. Các trường `SELLER_NAME`, `SELLER_INN`, `SELLER_OGRNIP`, `SELLER_ADDRESS` trong
cấu hình production vẫn chưa được cung cấp; khi điền, bộ build sẽ đưa vào chân trang.
Không suy ra rằng đã hoàn thành xác minh chủ thể, đăng ký với cơ quan quản lý hay rà soát
pháp lý. Thanh toán vẫn tắt. Trang điều khoản có tên «Пользовательское соглашение»;
chưa trình bày như một chào bán thương mại của ИП chưa xác định. Phải bổ sung thông tin
chủ thể và các điều kiện thương mại trước khi mở bán. Thông tin chủ thể của bên nhận
sự đồng ý vẫn cần hoàn thiện; không coi thương hiệu là danh tính pháp lý đã xác minh.
Phiên bản cũ và mới lưu trong `archive/<slug>/<version>.md`. Khi cập nhật phải đồng bộ
`legal-versions.json`, `assets/config.js` và URL cache của cấu hình trên các trang web.
Thay văn bản consent có thể khiến app hỏi lại đồng ý theo cơ chế hiện có.
Quy trình xử lý yêu cầu và các việc vận hành liên quan: [privacy-operations.md](privacy-operations.md).

## Ghi chú nghiên cứu cũ — 23.10.2026

Phần dưới là lịch sử nghiên cứu và câu hỏi cho chuyên gia, không phải mô tả hiện trạng
hay nội dung để xuất bản. Một số giả định đã thay đổi: email gửi mã dùng Yandex Mail,
hỗ trợ dùng Gmail, có Web Push qua dịch vụ bên ngoài, guest không lưu dữ liệu như tài khoản
đã xác nhận, xóa tài khoản qua hỗ trợ. Cần kiểm chứng lại các nhận định pháp lý bên dưới
trước khi sử dụng. Bộ tài liệu chưa được luật sư Nga xác nhận.

Bối cảnh: chủ app là công dân Việt Nam đăng ký **ИП** (hộ kinh doanh cá thể) tại Nga, có tài khoản
T-Bank. Người xem chủ yếu ở Nga. Dữ liệu cá nhân lưu ở Nga (Yandex Cloud), đăng nhập bằng **email
+ mã 6 số gửi qua email** (chủ app quyết định ngày 23.10.2026, thay cho số điện thoại +7 + SMS; thư
gửi qua dịch vụ ở Nga — Yandex Cloud Postbox; xem rủi ro ở mục 5.1), thanh toán qua T-Kassa, nội dung là phim ngắn do AI tạo, có xu (Монеты)
và vé VIP 7/30/365 ngày **không tự gia hạn**, có mục «Рекомендации» gợi ý theo lịch sử xem.

## 0. Gửi luật sư cái gì (cập nhật 23.10.2026, sau khi tra luật)

Gửi cho luật sư: **`zapiska-dlya-yurista.md`** (bản ghi chú tiếng Nga: dự án là gì, đã làm gì,
lập luận của mình kèm điều luật, câu hỏi cụ thể) **và 5 file trong `ru/`**. Các chỗ
`[ПРОВЕРИТЬ ЮРИСТУ: …]` trong văn bản là câu hỏi cho luật sư; `[ЗАПОЛНИТЬ: …]` là thông tin bạn
điền (mục 4).

Kết quả tra luật chính (đọc bản hiện hành trên consultant.ru / pravo.gov.ru ngày 23.10.2026):

1. **Đăng nhập bằng email (149-ФЗ điều 8 khoản 10).** Câu chữ của luật chỉ áp cho chủ là
   **pháp nhân Nga hoặc công dân Nga**. ИП của bạn là công dân Việt Nam nên, đọc đúng câu chữ,
   chưa bị phạt (КоАП 13.55, ИП 30–50 nghìn ₽, từ 07.07.2026). Chưa có tiền lệ nào; nếu sau
   này lập ООО thì luật áp ngay. Cách tuân thủ rẻ nếu luật sư khuyên: thêm nút «Яндекс ID» /
   «VK ID» (miễn phí) hoặc xác nhận số bằng cuộc gọi (khoảng 4 ₽/lần).
2. **Dữ liệu cá nhân (152-ФЗ).** Ô tick đồng ý + **nhật ký đồng ý trên máy chủ** (đã làm: loại,
   phiên bản văn bản, thời điểm, IP) là bằng chứng hợp lệ. Không cần banner cookie (trang không
   dùng analytics). Tin quảng cáo phải dừng **ngay** khi người dùng rút đồng ý (đã làm nút trong
   Профиль). Trước khi mở cửa phải **nộp thông báo cho Roskomnadzor** (mục 3).
3. **Tiếng Nga (168-ФЗ, từ 01.03.2026).** Chữ Latin «VIP» không có trong từ điển chuẩn → đổi thành
   **«ВИП»** (đã đổi trên web và trong văn bản; app và tên gói trong database đang được đổi). Tên
   «DramaRU» viết Latin: hỏi luật sư (đăng ký nhãn hiệu, hoặc thêm cách viết tiếng Nga).
4. **Bán hàng từ xa:** Nghị định 2463 đã được thay bằng **ПП № 657 (30.05.2026)** từ 01.09.2026.
   Web đã thêm: cơ quan thuế đăng ký ИП, số điện thoại, mô tả gói ВИП, «НДС не облагается»,
   cách khiếu nại và hoàn tiền, số đơn hàng sau khi trả tiền.
5. **Оферта:** đã sửa 4 điều khoản có thể vô hiệu theo ЗоЗПП điều 16 (5.4, 6.4/9.3, 7.5, 15.2).
6. **Hóa đơn 54-ФЗ và thuế:** hỏi kế toán một hay hai hóa đơn cho mỗi lần mua, và miễn НДС
   (ngưỡng 20 triệu ₽ năm 2026).
7. **Nhãn tuổi 16+ và nhãn «tạo bằng AI»** hiện là tự nguyện trên website; vẫn giữ.

## 1. Mỗi tài liệu là gì

| File | Tên tiếng Nga | Là gì | Luật bắt buộc |
|---|---|---|---|
| `ru/privacy-policy.md` | Политика в отношении обработки персональных данных | Chính sách xử lý dữ liệu cá nhân: thu gì, để làm gì, căn cứ pháp lý, lưu bao lâu, giao cho ai, quyền của người dùng, biện pháp bảo vệ | 152-ФЗ điều 18.1 (phải công bố, phải có ở mọi trang thu thập dữ liệu) |
| `ru/consent.md` | Согласие на обработку персональных данных | Văn bản đồng ý xử lý dữ liệu **tách riêng**. Phần А bắt buộc để dùng tài khoản; phần Б (nhận quảng cáo) tùy chọn, ô tick riêng | 152-ФЗ điều 9 (từ 01.09.2025 phải tách riêng khỏi mọi văn bản khác, luật 156-ФЗ); 38-ФЗ điều 18 cho quảng cáo |
| `ru/terms-offer.md` | Пользовательское соглашение (публичная оферта) | Điều khoản sử dụng + hợp đồng chào bán công khai: tài khoản, xu, VIP, giá, thanh toán, **hoàn tiền**, độ tuổi, giải quyết tranh chấp, thông tin người bán | Bộ luật Dân sự (ГК) điều 435–438, Luật bảo vệ người tiêu dùng (ЗоЗПП) điều 8–10, 16, 32 |
| `ru/recommendation-rules.md` | Правила применения рекомендательных технологий | Quy tắc dùng công nghệ gợi ý: dùng dữ liệu gì, nguồn ở đâu, thuật toán xếp hạng ra sao, cách tắt | 149-ФЗ điều 10.2-2 (từ 01.10.2023); phạt theo КоАП 13.56 từ 07.07.2026 |
| `ru/age-rating.md` | Политика возрастной маркировки контента | Quy trình phân loại độ tuổi 0+/6+/12+/16+/18+ cho từng phim, nội dung cấm, cách hiện ký hiệu | 436-ФЗ điều 6, 12, 14; 149-ФЗ điều 10.5 |

Ký hiệu trong văn bản:
- `[ЗАПОЛНИТЬ: …]` — chủ app điền (xem mục 4).
- `[ПРОВЕРИТЬ ЮРИСТУ: …]` — câu hỏi cụ thể cho luật sư, xóa sau khi luật sư trả lời.

## 2. Hiển thị ở đâu trong app và website

Đề xuất đăng mỗi tài liệu thành một trang HTML trên website ở Nga (có thể là trang tĩnh trên
Yandex Object Storage), đường dẫn cố định:
`/terms`, `/privacy`, `/consent`, `/recommendations`, `/age-rating`.

| Vị trí | Hiện gì |
|---|---|
| **Màn hình chào lần đầu mở app** (trước khi tạo tài khoản khách, vì tài khoản khách đã là dữ liệu cá nhân) | Link Пользовательское соглашение + Политика; **ô tick riêng, không tick sẵn**: «Я даю согласие на обработку персональных данных» kèm link `/consent`; nút «Принять и продолжить» chỉ bấm được khi đã tick |
| **Màn gắn email** (lưu tài khoản, nhập mã 6 số) | Link Политика; ô tick tùy chọn riêng cho phần Б «Я согласен(на) получать новости и специальные предложения» (không tick sẵn, không bắt buộc) |
| **Màn mua xu/VIP** (Android, website) | Dòng «Нажимая «Оплатить», вы принимаете условия оферты» + link `/terms`; ghi rõ «VIP-доступ не продлевается автоматически»; giá bằng rúp; link Политика vì email của tài khoản được dùng để gửi hóa đơn |
| **Tab «Рекомендации»** | Dòng thông báo «В Сервисе применяются рекомендательные технологии» + link `/recommendations` (ví dụ biểu tượng ⓘ ở góc) |
| **Hồ sơ → «Документы»** | Cả 5 tài liệu + thông tin người bán (mục dưới) |
| **Hồ sơ → «О сервисе» / chân trang website** | ФИО ИП, ИНН, ОГРНИП, địa chỉ, email nhận văn bản pháp lý, giờ hỗ trợ (149-ФЗ điều 10 khoản 2; ЗоЗПП điều 9) |
| **Ảnh bìa, trang phim, đầu mỗi tập** | Ký hiệu tuổi (0+…18+); đầu tập: góc khung hình, ~5 giây, ≥5% diện tích màn hình |
| **Trang cửa hàng** (RuStore, Google Play, App Store) | URL Политика; ký hiệu tuổi chung của app |

**iOS («chế độ reader», không bán gì trong app):** từ app iOS chỉ mở các trang tài liệu không có nút
mua, không có link tới trang thanh toán và không có lời kêu gọi mua (có thể làm một bản trang
riêng cho iOS). Cụm «В отдельных версиях Приложения (в том числе для iOS) функция покупки может
отсутствовать» trong оферта được viết để không phải nhắc tới trang mua.

Cấu hình app hiện chỉ có `TERMS_URL` và `PRIVACY_URL` (`app/lib/src/config.dart`, `app/env/*.json`):
cần thêm link cho Согласие, Правила рекомендаций, Политика маркировки (hoặc một `LEGAL_BASE_URL`).

### Việc kỹ thuật phát sinh từ các tài liệu (để người tích hợp xử lý)

1. Bảng lưu **nhật ký đồng ý** (user_id, loại: `pd` / `marketing`, số phiên bản văn bản, thời điểm
   đồng ý / rút lại, IP). Khi đổi phiên bản Согласие thì hỏi lại.
2. **Đăng nhập bằng email** (quyết định của chủ app 23.10.2026): email vừa để đăng nhập (app và
   website) vừa để nhận hóa đơn 54-ФЗ; thư gửi qua Yandex Cloud Postbox (ở Nga). Email **không**
   nằm trong danh sách cách xác thực của 149-ФЗ điều 8 khoản 10 (mục 5.1): nếu luật sư kết luận luật
   áp cho chủ app, phải thêm/chuyển sang cách hợp lệ (SMS tới số di động Nga +7 9XX, Госуслуги,
   VK ID, Яндекс ID, Сбер ID) trước khi phạt theo КоАП 13.55 có hiệu lực với mình.
3. Công tắc «Персональные рекомендации» trong hồ sơ; tắt thì «Рекомендации» và «Для вас» xếp theo
   độ phổ biến/mới/thứ tự biên tập. Nên có nút xóa phim khỏi «Продолжить просмотр».
4. Thuật toán gợi ý thật phải **khớp** mục 3–5 của `recommendation-rules.md` (hiện
   `get_drama_channel()`/`get_drama_feed()` mới chỉ xếp theo `sort_order`, chưa cá nhân hóa).
5. Cột độ tuổi cho `dramas` (0/6/12/16/18), huy hiệu trên bìa, lớp phủ đầu tập; nếu có 18+ thì ẩn
   đến khi người dùng xác nhận đủ 18 tuổi.
6. Xóa tài khoản: báo trước số xu đã mua/VIP còn lại và quyền đòi hoàn tiền; **lưu lại số dư lúc
   xóa** cùng dữ liệu thanh toán (оферта mục 10.8).
7. Tính hoàn tiền theo thứ tự tiêu xu trong оферта (xu thưởng tiêu trước, xu mua tiêu sau theo
   thứ tự nạp): có thể tính từ sổ `coin_transactions` = tổng xu mua − max(0, tổng đã tiêu − tổng xu thưởng).
8. Xóa tài khoản khách không hoạt động 12 tháng và không có xu mua/VIP; giữ nhật ký máy chủ
   ≤ 6 tháng; xoay vòng bản sao lưu (chính sách mục 4.1, 4.8, 7.3).
9. Chức năng bình luận đã được gỡ ngày 26.10.2026; app và API không còn cho đọc hoặc gửi bình luận.
10. Nhãn «Создано с использованием ИИ» trên trang phim.

## 3. Thông báo cho Roskomnadzor (pd.rkn.gov.ru)

Mọi người xử lý dữ liệu cá nhân bằng máy tính, kể cả ИП, phải nộp **уведомление о намерении
осуществлять обработку персональных данных** **trước khi** bắt đầu xử lý (152-ФЗ điều 22; phần
lớn trường hợp miễn trừ, ví dụ dữ liệu nhận theo hợp đồng với chính người dùng, đã bị bỏ từ
01.09.2022). Không nộp: phạt tới
100–300 nghìn rúp theo КоАП 13.11 khoản 10 từ 30.05.2025 (luật sư xác nhận mức áp cho ИП).

**Chuẩn bị trước (hồ sơ nội bộ, chưa có trong bộ nháp này, nhờ luật sư/chuyên gia ИБ làm):**
- Приказ о мерах по обработке ПДн, Положение об обработке ПДн (local acts, 152-ФЗ điều 18.1);
- Акт оценки вреда theo Приказ Роскомнадзора № 178 ngày 27.10.2022;
- Модель угроз và mức bảo vệ (уровень защищенности) theo Постановление Правительства № 1119
  ngày 01.11.2012 và biện pháp theo Приказ ФСТЭК № 21 ngày 18.02.2013;
- Mẫu Акт об уничтожении ПДн theo Приказ Роскомнадзора № 179 ngày 28.10.2022 (lưu 3 năm);
- Quy trình xử lý sự cố rò rỉ (báo Roskomnadzor trong 24 giờ và 72 giờ, 152-ФЗ điều 21 khoản 3.1);
- Hợp đồng ủy quyền xử lý (поручение, 152-ФЗ điều 6 khoản 3) với Yandex Cloud (máy chủ, video và
  gửi email qua Postbox; nếu dùng Unisender thì thêm hợp đồng với họ), dịch vụ hóa đơn điện tử/ОФД; kiểm tra hợp đồng T-Bank xem ngân hàng là оператор độc lập hay
  người xử lý theo ủy quyền.

**Các bước nộp:**
1. Vào https://pd.rkn.gov.ru → «Реестр операторов» → «Уведомление об обработке ПДн»
   (form: https://pd.rkn.gov.ru/operators-registry/notification/form/).
2. Chọn loại người xử lý là **индивидуальный предприниматель**; điền ФИО, ИНН, ОГРНИП, địa chỉ.
3. Với **từng mục đích** (lấy từ mục 4 của `privacy-policy.md`) điền: loại dữ liệu, nhóm chủ thể
   (пользователи сайта/приложения, лица, направившие обращения), căn cứ pháp lý, danh sách thao tác,
   cách xử lý (автоматизированная, с передачей по сети Интернет).
4. Các trường chung (152-ФЗ điều 22 khoản 3):
   - biện pháp bảo vệ theo điều 18.1 và 19, **có dùng công cụ mã hóa không và tên gì**
     (ví dụ TLS; luật sư/chuyên gia ИБ quyết định cách ghi);
   - người chịu trách nhiệm tổ chức xử lý: chính ИП, số điện thoại, địa chỉ, email
     (thông tin này sẽ **công khai** trong sổ đăng ký);
   - ngày bắt đầu xử lý; thời hạn/điều kiện chấm dứt (ví dụ «прекращение деятельности ИП»);
   - **chuyển dữ liệu ra nước ngoài: không**;
   - **vị trí cơ sở dữ liệu**: Nga, Yandex Cloud (ООО «Яндекс.Облако»), vùng ru-central1, địa chỉ
     trung tâm dữ liệu lấy từ hợp đồng/hỗ trợ Yandex Cloud;
   - thông tin về đảm bảo an toàn theo yêu cầu của Chính phủ (mức bảo vệ đã xác định ở trên).
5. Gửi bằng một trong ba cách: điện tử với **đăng nhập Госуслуги (ЕСИА)**; điện tử với **chữ ký
   điện tử đủ điều kiện (УКЭП)**; hoặc in ra, ký, gửi bưu điện tới Управление Роскомнадзора
   của vùng nơi đăng ký ИП.
6. Theo dõi tại https://pd.rkn.gov.ru/operators-registry/notification_check/. Sau khi được ghi vào
   sổ (trong vòng 30 ngày), điền **số đăng ký** vào mục 1.3 của chính sách.
7. Khi thông tin thay đổi (thêm mục đích, đổi nhà cung cấp, đổi địa chỉ…): nộp form sửa đổi
   (https://pd.rkn.gov.ru/operators-registry/notification/updateform/) **trước ngày 15 của tháng sau**.
   Khi ngừng xử lý: form chấm dứt trong 10 ngày làm việc.
8. Nếu sau này dùng dịch vụ nước ngoài nhận dữ liệu người dùng (analytics, push, lưu trữ…): phải nộp
   **уведомление о трансграничной передаче** riêng **trước** khi chuyển (152-ФЗ điều 12) và sửa
   chính sách.

## 4. Các ô chủ app cần điền

ФИО đầy đủ như trong ЕГРИП; ИНН; ОГРНИП, ngày đăng ký và cơ quan thuế đăng ký; địa chỉ nhận
thư; các email (hỗ trợ, dữ liệu cá nhân, văn bản pháp lý — có thể là một); tên miền; tên app
tiếng Nga; chữ trên các nút; tên/ИНН/địa chỉ dịch vụ gửi email (Yandex Cloud Postbox hoặc
Unisender), dịch vụ hóa đơn (касса/ОФД);
ИНН và địa chỉ của ООО «Яндекс.Облако» và АО «ТБанк» theo hợp đồng; số đăng ký Roskomnadzor;
bảng giá gói xu/VIP; dòng thuế НДС; ký hiệu tuổi chung của app; các thời hạn (lưu nhật ký,
xóa tài khoản khách, sao lưu, xu thưởng); yêu cầu thiết bị tối thiểu; tên các mục menu (phải
khớp giao diện tiếng Nga của app).

## 5. Danh sách việc luật sư phải xác nhận

1. **Luật xác thực người dùng — 149-ФЗ điều 8 khoản 10** (luật 406-ФЗ, hiệu lực 01.12.2023;
   phạt theo КоАП 13.55 từ 07.07.2026, luật 199-ФЗ ngày 26.06.2026: ИП 30–50 nghìn, tổ chức 500–700 nghìn rúp).
   - **App đăng nhập bằng email** (quyết định của chủ app), mà email **không** có trong danh sách
     cách xác thực của điều này (số điện thoại của nhà mạng Nga, Госуслуги/ЕСИА, ЕБС, hệ thống của
     pháp nhân Nga...). Đây là rủi ro chính của bộ tài liệu.
   - Văn bản luật áp cho chủ sở hữu «являющийся российским юридическим лицом или гражданином
     Российской Федерации»: ИП là **công dân Việt Nam** thì có thuộc phạm vi không? Nếu có thì
     đăng nhập bằng email có bị phạt không, và phải đổi sang cách nào.
   - **Tài khoản khách ẩn danh** (tạo tự động, chưa có email) có bị coi là «авторизация»
     bằng cách không hợp lệ không? Có nên chỉ cho xem miễn phí khi chưa lưu tài khoản, còn
     mua bắt buộc lưu tài khoản?
   - Các cách hợp lệ nếu phải thay email: SMS tới số di động Nga (+7 9XX; +7 6XX/7XX là Kazakhstan),
     Госуслуги, VK ID, Яндекс ID, Сбер ID.
2. **Công nghệ gợi ý — 149-ФЗ điều 10.2-2** và КоАП 13.56 (từ 07.07.2026; ИП 30–50 nghìn, tái
   phạm 60–100 nghìn). Nội dung và vị trí dòng thông báo theo yêu cầu của Roskomnadzor; quy tắc
   đã mô tả đủ «процессы и методы» và «виды сведений и источники» chưa.
3. **Giấy phép phát hành (прокатное удостоверение).** Luật 324-ФЗ ngày 31.07.2025 (hiệu lực
   01.03.2026) cuối cùng **không** bắt buộc dịch vụ online phải có прокатное удостоверение, nhưng
   Bộ Văn hóa có thể ra kết luận phim «дискредитирует традиционные ценности» và Roskomnadzor yêu
   cầu gỡ trong 1 ngày (áp cho phim và series, cả phim không có giấy phép). Luật sư xác nhận điều
   này áp cho phim ngắn dọc do AI tạo và có thay đổi nào sau tháng 8/2026.
   - **Rủi ro lớn khi app lớn:** khi có **hơn 100.000 người dùng ở Nga mỗi ngày**, app có thể bị
     đưa vào sổ «аудиовизуальный сервис» (149-ФЗ điều 10.5). Khi đó chủ sở hữu chỉ được là pháp nhân
     Nga hoặc **công dân Nga không có quốc tịch khác**; người nước ngoài chỉ được giữ tối đa 20%.
     **ИП của công dân Việt Nam không đáp ứng** → cần kế hoạch tái cấu trúc (ООО, cơ cấu sở hữu)
     trước khi đạt ngưỡng; kèm nghĩa vụ cài phần mềm đo khán giả, phát kênh truyền hình bắt buộc…
4. **Hóa đơn điện tử 54-ФЗ.** Dùng dịch vụ hóa đơn đám mây của T-Bank hay của bên khác; gửi hóa
   đơn qua email; khi mua xu thì «признак способа расчета» là полная предоплата/аванс hay
   полный расчет, «признак предмета расчета» là услуга hay иной предмет расчета; nếu là trả trước
   thì có phải in hóa đơn thứ hai mỗi lần tiêu xu không; hóa đơn hoàn tiền (возврат прихода).
   Phải thống nhất với оферта mục 9.2.
5. **Thuế: НДС/УСН** (nhờ kế toán). Từ 2026 thuế suất НДС chung là 22%; ИП trên УСН được miễn
   НДС nếu doanh thu năm trước ≤ 20 triệu rúp (2026), 15 triệu (2027), 10 triệu (2028) — luật
   425-ФЗ ngày 28.11.2025; trên ngưỡng có thể chọn 5%/7% không khấu trừ hoặc 22%. Ghi dòng
   НДС trên giá thế nào; chọn УСН «доходы» hay «доходы минус расходы» (phí T-Bank, Yandex Cloud,
   chi phí AI); tư cách cư trú thuế của chủ ИП; mã ngành ОКВЭД phù hợp (ví dụ 59.13, 63.12).
6. **Luật người tiêu dùng.** Hoàn tiền xu chưa dùng và ngày VIP chưa dùng theo ЗоЗПП điều 32
   (оферта mục 10); có được trừ «фактически понесенные расходы» (phí ngân hàng) không; các điều
   khoản cấm theo ЗоЗПП điều 16 khoản 2 (không được bắt buộc khiếu nại trước khi kiện, không được
   tự ý chấm dứt hợp đồng, không được tự đổi giá — xem оферта 5.4 về đổi giá mở tập bằng xu);
   nghĩa vụ nhận thẻ «Мир» và (theo lộ trình 2026–2028) rúp số khi doanh thu > 20 triệu
   (ЗоЗПП điều 16.1); trẻ vị thành niên tự mua.
7. **Tiếng Nga trong thông tin cho người tiêu dùng** — luật 168-ФЗ ngày 24.06.2025, hiệu lực
   01.03.2026: chữ «VIP» trong tên sản phẩm có cần đổi/kèm tiếng Nga («ВИП-доступ») không.
8. **Nội dung cấm và rủi ro cá nhân của chủ app là người nước ngoài** (quan trọng nhất):
   - «Tuyên truyền» quan hệ tình dục phi truyền thống, chuyển giới, **từ chối sinh con (childfree)**
     bị cấm với mọi lứa tuổi. Với **người nước ngoài**, КоАП 6.21 khoản 5–8 quy định phạt
     50–400 nghìn rúp **hoặc tạm giam tới 15 ngày, kèm trục xuất khỏi Nga** (bản sửa bởi luật
     401-ФЗ ngày 23.11.2024 thêm «отказ от деторождения»). Trục xuất kéo theo cấm nhập cảnh và mất
     giấy phép cư trú, tức là mất cả ИП.
   - Tòa án Tối cao Nga ngày 30.11.2023 xếp «международное движение ЛГБТ» là cực đoan: dùng biểu
     tượng có thể bị xử theo КоАП 20.3, tham gia/tài trợ có rủi ro hình sự (УК điều 282.2).
   - Phim «làm mất uy tín giá trị truyền thống» (324-ФЗ), chửi tục (нецензурная брань), ma túy,
     tự tử, bạo lực, sản phẩm của «иностранный агент», danh sách cấm cho trẻ em của 436-ФЗ điều 5.
   - Phim AI dùng khuôn mặt/giọng nói giống người thật cần sự đồng ý (ГК điều 152.1); quyền tác giả
     với nội dung AI và giấy phép thương mại của công cụ AI; luật về AI ký ngày 26.07.2026 (gắn nhãn
     AI tự nguyện, nền tảng > 500.000 người dùng/ngày phải cho phép gắn nhãn).
   - Đề nghị: luật sư soạn **bảng kiểm duyệt kịch bản** dùng trước khi sản xuất từng phim.
9. **Bình luận đã được gỡ (26.10.2026).** App không còn chức năng đăng/đọc bình luận; API
   bình luận và quyền đọc trực tiếp đã đóng. Khi rà soát pháp lý, dùng phạm vi tính năng hiện tại.
10. **Dữ liệu cá nhân nói chung.** Một ô tick đồng ý (không tick sẵn) có đủ thay cho văn bản ký
    tay/chữ ký điện tử không; căn cứ pháp lý cho từng mục đích trong chính sách (hợp đồng / luật /
    đồng ý / lợi ích hợp pháp); địa phương hóa dữ liệu (152-ФЗ điều 18 khoản 5, sửa bởi 23-ФЗ
    ngày 28.02.2025, hiệu lực 01.07.2025); **Yandex Cloud CDN** có node ngoài Nga hay nhà cung cấp
    phụ nước ngoài không; Apple/Google IAP (đang tắt mặc định) có tạo chuyển dữ liệu ra nước ngoài
    không; thời hạn lưu chứng từ thanh toán; dữ liệu trẻ em dưới 14 tuổi; mức phạt rò rỉ dữ liệu
    (КоАП 13.11 từ 30.05.2025, tới hàng triệu rúp) và tội hình sự УК 272.1.
11. **Quảng cáo** (nếu sau này có): đồng ý nhận tin quảng cáo (38-ФЗ điều 18), gắn nhãn quảng
    cáo online (erid) và báo cáo qua ОРД.
12. **Ngoài luật nhưng ảnh hưởng kinh doanh:** Apple App Review — app iOS chỉ «reader»
    (hướng dẫn 3.1.3(a)) nhưng vẫn cho **tiêu xu mua ở nơi khác để mở tập** trong app; Apple có thể
    coi là mở khóa nội dung ngoài In-App Purchase (3.1.1). Kiểm tra chính sách thanh toán hiện
    hành của Google Play/RuStore cho người dùng ở Nga.

## 6. Nguồn tham khảo (đã đọc tháng 10/2026)

Văn bản luật (consultant.ru, bản hiện hành):
- 152-ФЗ «О персональных данных»: https://www.consultant.ru/document/cons_doc_LAW_61801/
  — điều 9: https://www.consultant.ru/document/cons_doc_LAW_61801/6c94959bc017ac80140621762d2ac59f6006b08c/
  — điều 14: https://www.consultant.ru/document/cons_doc_LAW_61801/34585db685164ddd73440bf08348903bff6715aa/
  — điều 18: https://www.consultant.ru/document/cons_doc_LAW_61801/cbf4e15b7c330f9372e876cdf2bc928bad7950ef/
  — điều 18.1: https://www.consultant.ru/document/cons_doc_LAW_61801/eeeebe22bf738fd65bb66b95cc278911ae2525ee/
  — điều 19: https://www.consultant.ru/document/cons_doc_LAW_61801/ca9e5658710519f09ab2fdb8196fcb3eb024a051/
  — điều 20: https://www.consultant.ru/document/cons_doc_LAW_61801/7aeb0acd5aa76dbc888a07e52ca06a92568c6e96/
  — điều 21: https://www.consultant.ru/document/cons_doc_LAW_61801/d3fe43a7c415353b17faab255bc0de92bea127da/
  — điều 22: https://www.consultant.ru/document/cons_doc_LAW_61801/d996966e22e1320c9de1ab82d9f6be12c3d9d765/
- 149-ФЗ «Об информации…»: https://www.consultant.ru/document/cons_doc_LAW_61798/
  — điều 8 (khoản 10, xác thực): https://www.consultant.ru/document/cons_doc_LAW_61798/78b773a28f3ad19eb234697b20ab1d48c09f748a/
  — điều 10 (thông tin chủ website): https://www.consultant.ru/document/cons_doc_LAW_61798/546dcc703c0a1e08647b40a2eeaf9461168c7cb1/
  — điều 10.1 (ОРИ): https://www.consultant.ru/document/cons_doc_LAW_61798/9ab7abe2b9fe407f507610f7e6e14a951d575585/
  — điều 10.2-2 (gợi ý): https://www.consultant.ru/document/cons_doc_LAW_61798/2a69c627d62738291fe0a0fd4c1253385e730784/
  — điều 10.5 (аудиовизуальный сервис): https://www.consultant.ru/document/cons_doc_LAW_61798/0ff70d43277fd6615ce7064c3990f1a1977391a4/
- 436-ФЗ «О защите детей от информации…»: https://www.consultant.ru/document/cons_doc_LAW_108808/
  — điều 5: https://www.consultant.ru/document/cons_doc_LAW_108808/9083b03e61777d3fe172fb3ef707a10e10688262/
  — điều 6: https://www.consultant.ru/document/cons_doc_LAW_108808/6fca9c26908d9ea57af1348f34c9630d15533d16/
  — điều 12: https://www.consultant.ru/document/cons_doc_LAW_108808/553f0edac652ab327b379960f12fa3f0cbdd65d6/
  — điều 14: https://www.consultant.ru/document/cons_doc_LAW_108808/b663a547cc140a293671b9fc316f76f70c99e59f/
- Закон «О защите прав потребителей»: https://www.consultant.ru/document/cons_doc_LAW_305/
  — điều 16: https://www.consultant.ru/document/cons_doc_LAW_305/9eb0f127ead4dc57e7d0a9d4954cf264c4b3cea8/
  — điều 16.1: https://www.consultant.ru/document/cons_doc_LAW_305/287ba272fb77db736b18354d3eec00164e7fd104/
  — điều 32: https://www.consultant.ru/document/cons_doc_LAW_305/758e2cfdf136a621c8f66dcb3372b772c7b5e6e8/
- КоАП: https://www.consultant.ru/document/cons_doc_LAW_34661/
  — điều 6.17: https://www.consultant.ru/document/cons_doc_LAW_34661/6cf7fd56ba2f8ca36e55ef067ade386bc0d080f6/
  — điều 6.21: https://www.consultant.ru/document/cons_doc_LAW_34661/5b103e878283a04f8ea2130f38e19f10b516b626/
  — điều 13.11: https://www.consultant.ru/document/cons_doc_LAW_34661/1f421640c6775ff67079ebde06a7d2f6d17b96db/

Cổng Roskomnadzor:
- Nộp thông báo: https://pd.rkn.gov.ru/operators-registry/notification/
- Tra trạng thái: https://pd.rkn.gov.ru/operators-registry/notification_check/

Tin tức và phân tích (nguồn thứ cấp, luật sư cần đối chiếu bản gốc):
- Đồng ý tách riêng từ 01.09.2025 (156-ФЗ): https://kontur.ru/articles/1577
- Thay đổi dữ liệu cá nhân 2025–2026, mức phạt: https://www.klerk.ru/blogs/fedresurs/680031/ ,
  https://buh.ru/articles/shtrafy-za-personalnye-dannye-s-30-maya-2025-goda-utechka-v-internet-neuvedomlenie-rkn-o-nachale-obr.html
- Luật 199-ФЗ ngày 26.06.2026 (КоАП 13.55, 13.56): https://ppt.ru/obzory/vstupaet-v-silu/federalnyy-zakon-26-06-2026-199-fz ,
  https://buh.ru/articles/novye-shtrafy-dlya-saytov-s-7-iyulya-kogo-i-na-skolko-mogut-oshtrafovat.html ,
  https://www.comnews.ru/content/245780/2026-06-11/2026-w24/1008/poyavilis-shtrafy-za-narushenie-pravil-avtorizacii-i-ispolzovaniya-rekomendatelnykh-algoritmov
- Công nghệ gợi ý 2026: https://www.it-lex.ru/article/zakon-o-rekomendatelnyh-tekhnologiyah-v-2026-shtraf-polmilliona
- Luật 324-ФЗ ngày 31.07.2025 (giá trị truyền thống, dịch vụ online): https://ppt.ru/obzory/vstupaet-v-silu/federalnyy-zakon-31-07-2025-324-fz ,
  https://www.cnews.ru/news/top/2025-07-23_onlajn-kinoteatry_i_sotsseti
- Bộ Văn hóa giải thích cơ chế từ 01.03.2026: https://www.vedomosti.ru/media/articles/2026/02/10/1175361-minkulturi-razyasnilo
- НДС/УСН 2026 (425-ФЗ): https://ppt.ru/news/idea/byudzhetnyy-paket-na-2026-2028-gody-i-nalogovye-izmeneniya ,
  thư ФНС ngày 30.12.2025 № СД-4-3/11836@ (tìm trên nalog.gov.ru)
- Tiếng Nga trong thông tin tiêu dùng (168-ФЗ): https://kurs.alfabank.ru/articles/zapret-inostrannyh-slov-chto-izmenitsya/
- Luật AI và gắn nhãn (07–08/2026): https://www.vedomosti.ru/technology/news/2026/07/08/1212168-zakon-o-razvitii-ii ,
  https://ria.ru/20260726/putin-2107081778.html
- Hóa đơn đám mây của T-Bank: https://www.tbank.ru/kassa/solution/check/
- Thực tiễn trục xuất người nước ngoài theo КоАП 6.21: https://zona.media/news/2025/08/19/sharipov
