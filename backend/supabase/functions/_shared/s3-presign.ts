// Presigned PUT URL cho Object Storage tương thích S3 (Yandex Cloud), tự viết theo SigV4
// (getSignedUrl của aws-sdk không dùng được trong Deno). Không phụ thuộc gì ngoài Web Crypto
// có sẵn trong edge runtime, để trang quản trị đẩy file thẳng từ trình duyệt lên bucket:
// khóa S3 chỉ nằm trong biến môi trường của hàm, không bao giờ tới trình duyệt.
//
// Signature Version 4, query string (presigned), payload UNSIGNED-PAYLOAD:
//   https://docs.aws.amazon.com/AmazonS3/latest/API/sigv4-query-string-auth.html
// Yandex Object Storage hiểu đúng dạng này (S3-compatible API):
//   https://yandex.cloud/ru/docs/storage/s3/

const enc = new TextEncoder();

// RFC 3986: encodeURIComponent còn sót ! ' ( ) * là chưa mã hóa
const uriEncode = (s: string) =>
  encodeURIComponent(s).replace(/[!'()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`);

const hex = (buf: ArrayBuffer | Uint8Array) =>
  [...(buf instanceof Uint8Array ? buf : new Uint8Array(buf))]
    .map((b) => b.toString(16).padStart(2, '0')).join('');

async function sha256Hex(data: string) {
  return hex(await crypto.subtle.digest('SHA-256', enc.encode(data)));
}

async function hmac(key: ArrayBuffer | Uint8Array, data: string) {
  const bytes = key instanceof Uint8Array ? Uint8Array.from(key) : new Uint8Array(key);
  const cryptoKey = await crypto.subtle.importKey(
    'raw', bytes,
    { name: 'HMAC', hash: 'SHA-256' }, false, ['sign'],
  );
  return new Uint8Array(await crypto.subtle.sign('HMAC', cryptoKey, enc.encode(data)));
}

export type PresignOptions = {
  endpoint: string; // https://storage.yandexcloud.net
  region: string; // ru-central1
  bucket: string;
  key: string; // videos/<slug>/ep-001.mp4 (đã hợp lệ SAFE_KEY, hàm không kiểm lại)
  accessKeyId: string;
  secretAccessKey: string;
  expiresInSeconds: number; // Yandex/S3 cho tối đa 604800
  contentType?: string; // nếu ký thì trình duyệt phải PUT với đúng Content-Type này
  contentLength?: number; // nếu ký thì S3 từ chối body khác độ dài này
  cacheControl?: string; // như scripts/upload-videos.mjs: CDN cache "как у источника"
};

// Trả về URL đã ký; kèm headers bắt buộc khi PUT (chỉ những header đã được ký).
export async function presignPutUrl(opts: PresignOptions) {
  const url = new URL(opts.endpoint);
  const host = url.host; // endpoint không được có path

  const now = new Date();
  const amzDate = now.toISOString().replace(/[-:]/g, '').replace(/\.\d{3}/, ''); // 20261025T120000Z
  const dateStamp = amzDate.slice(0, 8);
  const scope = `${dateStamp}/${opts.region}/s3/aws4_request`;

  // SigV4 bắt buộc: header được ký phải liệt kê theo thứ tự bảng chữ cái
  const signedHeaders: Array<[string, string]> = [
    ...(opts.cacheControl ? [['cache-control', opts.cacheControl]] as Array<[string, string]> : []),
    ...(opts.contentLength != null ? [['content-length', String(opts.contentLength)]] as Array<[string, string]> : []),
    ...(opts.contentType ? [['content-type', opts.contentType]] as Array<[string, string]> : []),
    ['host', host],
  ];
  const query = new Map<string, string>([
    ['X-Amz-Algorithm', 'AWS4-HMAC-SHA256'],
    ['X-Amz-Credential', `${opts.accessKeyId}/${scope}`],
    ['X-Amz-Date', amzDate],
    ['X-Amz-Expires', String(Math.floor(opts.expiresInSeconds))],
    ['X-Amz-SignedHeaders', signedHeaders.map(([k]) => k).join(';')],
    // như aws-sdk: payload không được băm (trình duyệt không tính sha256 trước khi gửi);
    // S3 nhận biết qua tham số này trong chuỗi truy vấn
    ['X-Amz-Content-Sha256', 'UNSIGNED-PAYLOAD'],
  ]);
  const canonicalQuery = [...query.entries()]
    .map(([k, v]) => [uriEncode(k), uriEncode(v)] as const)
    .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
    .map(([k, v]) => `${k}=${v}`)
    .join('&');

  // path-style: https://endpoint/<bucket>/<key> (forcePathStyle trong upload-videos.mjs)
  const canonicalUri = `/${opts.bucket}/${opts.key.split('/').map(uriEncode).join('/')}`;
  const canonicalRequest = [
    'PUT',
    canonicalUri,
    canonicalQuery,
    signedHeaders.map(([k, v]) => `${k}:${v}\n`).join(''),
    signedHeaders.map(([k]) => k).join(';'),
    'UNSIGNED-PAYLOAD',
  ].join('\n');

  const stringToSign = [
    'AWS4-HMAC-SHA256',
    amzDate,
    scope,
    await sha256Hex(canonicalRequest),
  ].join('\n');

  const kDate = await hmac(enc.encode(`AWS4${opts.secretAccessKey}`), dateStamp);
  const kRegion = await hmac(kDate, opts.region);
  const kService = await hmac(kRegion, 's3');
  const kSigning = await hmac(kService, 'aws4_request');
  const signature = hex(await hmac(kSigning, stringToSign));

  return {
    url: `${url.origin}${canonicalUri}?${canonicalQuery}&X-Amz-Signature=${signature}`,
    headers: Object.fromEntries(signedHeaders.filter(([k]) => k !== 'host').map(([k, v]) => [k, v])),
  };
}
