# Xác minh 7 phát hiện từ scan Semgrep OWASP — DramaRU

Ngày: 2026-10-25 · Quy trình: fp-check (standard verification, batch triage)
PoC chạy được: `pocs/poc-f1-open-redirect.mjs`, `pocs/poc-f2-attribute-injection.mjs`

**Kết luận: 0 TRUE POSITIVE / 7 FALSE POSITIVE. Không có chuỗi khai thác (exploit chain) khả thi — không phát hiện nào sống sót đủ để ghép nối.**

---

## F1 — Open redirect qua `location.replace(next)` — ❌ FALSE POSITIVE (đã PoC)

- **Claim**: `?next=` từ query string điều khiển đích của `location.replace` (login.js:136,170).
- **Data flow**: `location.search` → `URLSearchParams.get('next')` (login.js:9) → **`safeNext()`** (core.js:79-88) → `location.replace(next)`. 1 trust boundary, không async phức tạp → standard route.
- **Chuỗi validate trong safeNext**: (1) phải là string, (2) phải bắt đầu `/`, (3) cấm `//` đầu, (4) cấm `\` toàn chuỗi, (5) parse `new URL(value, location.origin)`, (6) **kiểm `url.origin === location.origin`** (bẫy mọi case parser biến đổi như `/\t/evil.com` → `//evil.com`), (7) cấm pathname bắt đầu `//`, (8) chỉ trả `pathname + search` — không bao giờ scheme/host.
- **Attacker control**: CÓ — kẻ tấn công hoàn toàn kiểm soát `next` (đó là lý do đáng verify kỹ).
- **PoC (negative)**: import hàm `safeNext` **thật** từ core.js, bắn 28 payload gồm mọi dạng bypass đã biết (protocol-relative, backslash-authority, tab/LF/CR stripping, dot-segment `/.//`, `/%2e//`, scheme smuggling, null byte…). Kết quả: 19 payload bị fallback `/account/`, 9 payload còn lại quy về path cùng origin (`/%2f%2fevil.com` là *path* trên site, không phải authority). Không payload nào thoát origin. Case hợp lệ (`/vip/?plan=x`) đi qua nguyên vẹn.
- **Devil's advocate Q7** (không bịa mitigation): đã grep toàn bộ sink điều hướng trong `web/src/assets/js` — login.js là nơi duy nhất URL param chảy tới điều hướng; các sink khác là literal, `loginUrl(path-tự-tạo)`, hoặc qua `isPaymentUrl` (regex neo chuẩn `(^|\.)(tinkoff|tbank)\.ru$` + yêu cầu https). Không có `<base>` tag. Rule Semgrep không thấy được sanitizer xuyên 2 file (giới hạn OSS) — đây là gốc của false positive.

## F2 — Attribute injection qua `{{{BODY_ATTRS}}}` — ❌ FALSE POSITIVE (đã PoC)

- **Claim**: biến template không ngoặc trong `<body>` cho phép chèn attribute (layout.html:18).
- **Data flow**: `body` ← hằng số trong PAGES (build.mjs:47-48, chỉ `'data-pay-mode': 'success'|'fail'`) → `attrs = \` ${k}="${esc(v)}"\`` (build.mjs:354) → `esc()` escape `& < > " '` (build.mjs:126-127) → `{{{BODY_ATTRS}}}` chèn raw lúc **build** (site tĩnh, không runtime input).
- **Attacker control**: KHÔNG — không có đường nào từ input người dùng/runtime tới giá trị này.
- **PoC (negative)**: đối chiếu nguyên văn `esc` với source build.mjs (PoC tự hét lên nếu build.mjs đổi), bắn 4 payload attribute-injection qua đúng pipeline — mọi `"` thành `&quot;`, không thoát khỏi attribute.

## F3 — Port 80/443 mở mọi interface — ❌ FALSE POSITIVE (by design)

- **Claim**: 3 port của Caddy exposed `0.0.0.0` mở rộng mặt tấn công (docker-compose.yml:44-46).
- **Verify**: Caddy **là** điểm vào công khai cố ý duy nhất của dịch vụ web (HTTPS + Let's Encrypt). Sau nó: `{$API_HOST}` → kong, `{$STUDIO_HOST}` → basic_auth + IP allowlist (Caddyfile:41-58), `{$SITE_URL}` → file tĩnh + header bảo mật. Port công khai là điều kiện tồn tại của dịch vụ, không phải lỗi.
- **Ghi chú hardening** (không phải finding): `STUDIO_ALLOW_IPS` mặc định `0.0.0.0/0 ::/0` — khi lên production nên đặt CIDR IP thật.

## F4 — Google Service Account key — ❌ FALSE POSITIVE

- **Claim**: key lộ trong `deploy/functions.env.example:62`.
- **Verify**: dòng 62 là `# GOOGLE_SERVICE_ACCOUNT_JSON='{"type":"service_account",...}'` — **bị comment**, giá trị là placeholder rút gọn `...` trong file mẫu. Grep toàn dự án (ngoài node_modules) cho `BEGIN PRIVATE KEY` / `private_key` / `service_account`: chỉ thấy các placeholder bị comment. Không có credential thật → không có gì để khai thác.

## F5 — `wget` HTTP không mã hóa — ❌ FALSE POSITIVE

- **Claim**: truyền không mã hóa (docker-compose.yml:189).
- **Verify**: Docker healthcheck `wget --spider http://localhost:9999/health` — loopback **trong** network namespace của container gotrue, không qua mạng, không mang dữ liệu nhạy cảm. Không có kẻ tấn công trên đường truyền.

## F6 — Rule Struts/Spark khớp file Flutter — ❌ FALSE POSITIVE (rule mismatch)

- **Claim**: 5 match `struts-xml-action-name` trên AndroidManifest.xml + 1 match `spark-route-handler` trên build.gradle.kts (mức INFO).
- **Verify**: đây là rule **kiểm kê entrypoint** của hệ Java Struts/Spark; nó khớp cú pháp hình thức `<action android:name=...>` trong manifest và từ "delete(...)" trong Gradle — không phải claim lỗ hổng, không có input kẻ tấn công, không sink. Nhiễu do ruleset bên thứ ba quét unscoped lên file Flutter.

## F7 — `eval` trong gradlew / Pods-Runner-frameworks.sh — ❌ FALSE POSITIVE

- **Claim**: thực thi động (4 match ERROR của apiiro).
- **Verify**:
  - `gradlew:133,135`: vòng lặp chuyển đối số Cygwin chuẩn của Gradle wrapper (có trong mọi project Android) — input là đối số CLI của chính developer.
  - `gradlew:157`: `eval splitJvmOpts $DEFAULT_JVM_OPTS $JAVA_OPTS $GRADLE_OPTS` — dòng chuẩn của wrapper, env do developer tự đặt.
  - `Pods-Runner-frameworks.sh:174`: `eval "$code_sign_cmd"` — script do `pod install` sinh ra, chạy lúc build Xcode trên máy dev với build setting của chính máy.
- **Threat model**: chạy trên máy developer lúc build; kẻ tấn công điều khiển được các input này (argv/env/build settings) đã có quyền chạy code tùy ý trên máy đó rồi — không có trust boundary nào bị vượt. Góc supply-chain (ai đó sửa file trong repo) nằm ngoài threat model của scanner finding này.

---

## Cách chạy lại PoC

```bash
node static_analysis_semgrep_1/pocs/poc-f1-open-redirect.mjs
node static_analysis_semgrep_1/pocs/poc-f2-attribute-injection.mjs
```

Cả hai exit 0 = mọi payload bị chặn; exit 1 = có payload thoát (khi đó finding chuyển thành TRUE POSITIVE). PoC tự kiểm tra source còn khớp (F1: chữ ký `safeNext` trong core.js; F2: nguyên văn `esc` trong build.mjs) — nếu code đổi, PoC báo lỗi thay vì chạy với code cũ.
