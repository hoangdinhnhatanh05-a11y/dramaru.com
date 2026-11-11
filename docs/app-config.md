# Cấu hình app từ server: ép cập nhật, nhắc cập nhật, bảo trì

Từ bản có migration `20261111000200_app_config.sql`, mỗi lần mở app và mỗi lần quay lại app
(tối đa 5 phút một lần), app gọi `get_app_config` với **nền tảng** (`ios` / `android`) và **số build**
của chính nó. Số build là số sau dấu `+` trong `app/pubspec.yaml` (`1.0.2+8` → 8), cũng là
CFBundleVersion trên iOS và versionCode trên Android. App không gửi gì khác, nên hàm này chạy được
cả trước màn hình đồng ý.

Sửa trong Studio (SSH tunnel, SQL chạy bằng postgres), không cần build lại app:

| Khoá `app_settings` | Ý nghĩa |
| --- | --- |
| `app_min_build` | `{"ios":N,"android":N}`: build **thấp hơn N** bị chặn bằng màn «Обновите приложение» |
| `app_latest_build` | `{"ios":N,"android":N}`: build thấp hơn N thấy banner «Доступна новая версия», đóng được |
| `app_store_urls` | link mở khi bấm «Обновить»; chỉ nhận `https://` |
| `maintenance` | `{"enabled":true,"message":"..."}` chặn mọi màn hình bằng «Идут технические работы» |

```sql
-- sau khi build 9 đã duyệt xong trên cả hai store: nhắc mọi người cập nhật
update public.app_settings set value='{"ios":9,"android":9}' where key='app_latest_build';
-- bắt buộc cập nhật (ví dụ đổi API, sửa lỗi bảo mật): build 8 trở xuống bị chặn
update public.app_settings set value='{"ios":9,"android":9}' where key='app_min_build';
-- bảo trì; message trống thì app hiện câu mặc định
update public.app_settings set value='{"enabled":true,"message":"Вернёмся к 03:00 МСК"}' where key='maintenance';
update public.app_settings set value='{"enabled":false,"message":""}' where key='maintenance';
```

Lưu ý:
- **Chỉ tăng `app_min_build` khi build mới đã có trên store cho mọi người tải**, kể cả RuStore nếu có.
  Nếu không, người dùng bị chặn mà không có gì để cập nhật.
- **Không bật `maintenance` lúc Apple hoặc Google đang duyệt**: người duyệt chỉ thấy màn bảo trì
  và sẽ từ chối bản build.
- Link Android mặc định là Google Play. Nếu phát hành trên RuStore, đổi `app_store_urls.android`
  hoặc dùng `market://details?id=com.dramaru.app` (cần thử trên máy có RuStore trước).
- App **không chặn gì khi không hỏi được server** (mất mạng, server chưa có migration). Bảo trì chỉ
  hiện khi API còn trả lời; nếu VPS sập thì app vẫn báo lỗi mạng như bình thường.
- Các bản build cũ hơn tính năng này (1.0.2 (8) trở về trước) không đọc cấu hình, nên không ép
  chúng cập nhật được. Ép được từ bản build đầu tiên có tính năng này trở đi.

Kiểm tra: `backend/tests/app-config.sql` (DB local, BEGIN/ROLLBACK) và `app/test/app_config_test.dart`.
