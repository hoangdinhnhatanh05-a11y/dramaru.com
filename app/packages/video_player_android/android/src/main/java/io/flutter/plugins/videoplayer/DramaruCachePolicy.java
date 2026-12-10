package io.flutter.plugins.videoplayer;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.net.URI;
import java.util.Locale;

final class DramaruCachePolicy {
  private static final String KEY_PREFIX = "dramaru:v1:";

  private DramaruCachePolicy() {}

  static boolean shouldCache(@Nullable String url) {
    if (url == null || url.isEmpty()) {
      return false;
    }
    try {
      URI uri = URI.create(url);
      String scheme = uri.getScheme();
      if (scheme == null
          || (!"http".equalsIgnoreCase(scheme) && !"https".equalsIgnoreCase(scheme))) {
        return false;
      }
      String rawPath = uri.getRawPath();
      if (rawPath == null || rawPath.isEmpty()) {
        return false;
      }
      String lower = rawPath.toLowerCase(Locale.ROOT);
      if (lower.endsWith(".m3u8")
          || lower.endsWith(".vtt")
          || lower.contains("/functions/v1/")) {
        return false;
      }
      return true;
    } catch (RuntimeException e) {
      return false;
    }
  }

  @NonNull
  static String cacheKey(@NonNull String url) {
    try {
      URI uri = URI.create(url);
      String rawAuthority = uri.getRawAuthority();
      String rawPath = uri.getRawPath();
      String rawQuery = uri.getRawQuery();
      if (rawAuthority == null
          || rawAuthority.isEmpty()
          || rawPath == null
          || rawPath.isEmpty()
          || rawQuery == null
          || rawQuery.isEmpty()) {
        return url;
      }
      boolean hasMd5 = false;
      boolean hasExpires = false;
      int start = 0;
      int len = rawQuery.length();
      while (start <= len) {
        int amp = rawQuery.indexOf('&', start);
        int end = amp >= 0 ? amp : len;
        if (end > start) {
          int eq = rawQuery.indexOf('=', start);
          int keyEnd = (eq >= 0 && eq < end) ? eq : end;
          String key = rawQuery.substring(start, keyEnd);
          if ("md5".equals(key)) {
            hasMd5 = true;
          } else if ("expires".equals(key)) {
            hasExpires = true;
          }
          if (hasMd5 && hasExpires) {
            return KEY_PREFIX + rawAuthority.toLowerCase(Locale.ROOT) + rawPath;
          }
        }
        if (amp < 0) {
          break;
        }
        start = amp + 1;
      }
      return url;
    } catch (RuntimeException e) {
      return url;
    }
  }
}
