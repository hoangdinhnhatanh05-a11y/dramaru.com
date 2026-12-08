package io.flutter.plugins.videoplayer;

import android.net.Uri;
import android.util.Log;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.TransferListener;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

@OptIn(markerClass = UnstableApi.class)
final class DramaruPlaylistMemoryCache {
  static final String TAG = "DramaruMediaCache";

  static final int MAX_ENTRIES = 64;
  static final int MAX_ENTRY_BYTES = 256 * 1024;
  static final long DEFAULT_TTL_MS = 180_000L;
  static final long MAX_TTL_MS = 300_000L;
  static final long EXP_SAFETY_MARGIN_MS = 30_000L;

  interface Clock {
    long currentTimeMillis();
  }

  private static final class Holder {
    static final DramaruPlaylistMemoryCache INSTANCE =
        new DramaruPlaylistMemoryCache(System::currentTimeMillis, MAX_ENTRIES);
  }

  static final class Entry {
    final byte[] data;
    @Nullable final Uri resolvedUri;
    final Map<String, List<String>> responseHeaders;
    final long expiresAtMs;

    Entry(
        @NonNull byte[] data,
        @Nullable Uri resolvedUri,
        @NonNull Map<String, List<String>> responseHeaders,
        long expiresAtMs) {
      this.data = data;
      this.resolvedUri = resolvedUri;
      this.responseHeaders = responseHeaders;
      this.expiresAtMs = expiresAtMs;
    }
  }

  final Clock clock;
  private final Object lock = new Object();
  private final LinkedHashMap<String, Entry> entries;

  DramaruPlaylistMemoryCache(@NonNull Clock clock) {
    this(clock, MAX_ENTRIES);
  }

  DramaruPlaylistMemoryCache(@NonNull Clock clock, int maxEntries) {
    this.clock = clock;
    final int capacityLimit = Math.max(1, maxEntries);
    this.entries =
        new LinkedHashMap<String, Entry>(16, 0.75f, true) {
          @Override
          protected boolean removeEldestEntry(
              Map.Entry<String, DramaruPlaylistMemoryCache.Entry> eldest) {
            return size() > capacityLimit;
          }
        };
  }

  @NonNull
  static DramaruPlaylistMemoryCache shared() {
    return Holder.INSTANCE;
  }

  static boolean isEligible(@Nullable DataSpec spec) {
    if (spec == null
        || spec.httpMethod != DataSpec.HTTP_METHOD_GET
        || spec.position != 0
        || spec.length != C.LENGTH_UNSET
        || spec.uri == null) {
      return false;
    }
    String scheme = spec.uri.getScheme();
    if (scheme == null
        || (!"http".equalsIgnoreCase(scheme) && !"https".equalsIgnoreCase(scheme))) {
      return false;
    }
    String path = spec.uri.getPath();
    if (path == null || path.isEmpty()) {
      return false;
    }
    String lower = path.toLowerCase(Locale.ROOT);
    return lower.endsWith(".m3u8") || lower.endsWith(".vtt");
  }

  static long computeTtlMs(@NonNull Uri uri, long nowMs) {
    String expParam;
    try {
      expParam = uri.getQueryParameter("exp");
    } catch (UnsupportedOperationException e) {
      return DEFAULT_TTL_MS;
    }
    if (expParam == null || expParam.isEmpty()) {
      return DEFAULT_TTL_MS;
    }
    final long expSec;
    try {
      expSec = Long.parseLong(expParam);
    } catch (NumberFormatException e) {
      return 0L;
    }
    if (expSec <= 0L) {
      return 0L;
    }
    if (expSec > Long.MAX_VALUE / 1000L) {
      return MAX_TTL_MS;
    }
    long remainingMs = (expSec * 1000L) - nowMs - EXP_SAFETY_MARGIN_MS;
    return Math.min(MAX_TTL_MS, remainingMs);
  }

  @NonNull
  DataSource wrap(@NonNull DataSource direct) {
    return new CachingDataSource(direct);
  }

  @Nullable
  Entry getValidEntry(@NonNull String key) {
    long nowMs = clock.currentTimeMillis();
    synchronized (lock) {
      Entry entry = entries.get(key);
      if (entry == null) {
        return null;
      }
      if (nowMs >= entry.expiresAtMs) {
        entries.remove(key);
        return null;
      }
      return entry;
    }
  }

  void putEntry(@NonNull String key, @NonNull Entry entry) {
    synchronized (lock) {
      entries.put(key, entry);
    }
  }

  @NonNull
  static Map<String, List<String>> copyHeaders(
      @Nullable Map<String, List<String>> headers) {
    if (headers == null || headers.isEmpty()) {
      return Collections.emptyMap();
    }
    Map<String, List<String>> copy = new HashMap<>(headers.size());
    for (Map.Entry<String, List<String>> entry : headers.entrySet()) {
      List<String> values = entry.getValue();
      copy.put(
          entry.getKey(),
          values == null
              ? Collections.emptyList()
              : Collections.unmodifiableList(new ArrayList<>(values)));
    }
    return Collections.unmodifiableMap(copy);
  }

  private final class CachingDataSource implements DataSource {
    private final DataSource direct;

    @Nullable private Entry hitEntry;
    @Nullable private Uri hitUri;
    private int hitOffset;

    private boolean directOpened;
    @Nullable private String captureKey;
    @Nullable private Uri captureRequestUri;
    @Nullable private ByteArrayOutputStream captureBuffer;
    private boolean captureAbandoned;

    CachingDataSource(@NonNull DataSource direct) {
      this.direct = direct;
    }

    @Override
    public void addTransferListener(@NonNull TransferListener transferListener) {
      direct.addTransferListener(transferListener);
    }

    @Override
    public long open(@NonNull DataSpec dataSpec) throws IOException {
      resetState();

      boolean eligible = isEligible(dataSpec);
      if (eligible) {
        String key = dataSpec.uri.toString();
        Entry cached = getValidEntry(key);
        if (cached != null) {
          hitEntry = cached;
          hitUri = cached.resolvedUri != null ? cached.resolvedUri : dataSpec.uri;
          hitOffset = 0;
          if (Log.isLoggable(TAG, Log.DEBUG)) {
            Log.d(TAG, "ram-hit " + cached.data.length + " B " + dataSpec.uri.getLastPathSegment());
          }
          return cached.data.length;
        }
      }

      long length = direct.open(dataSpec);
      directOpened = true;

      if (eligible) {
        long ttlMs = computeTtlMs(dataSpec.uri, clock.currentTimeMillis());
        boolean sizeAcceptable =
            length == C.LENGTH_UNSET || (length >= 0 && length <= MAX_ENTRY_BYTES);
        if (ttlMs > 0L && sizeAcceptable) {
          captureKey = dataSpec.uri.toString();
          captureRequestUri = dataSpec.uri;
          int initialCapacity = (length > 0 && length <= MAX_ENTRY_BYTES) ? (int) length : 4096;
          captureBuffer = new ByteArrayOutputStream(initialCapacity);
        }
      }

      return length;
    }

    @Override
    public int read(@NonNull byte[] buffer, int offset, int length) throws IOException {
      if (length == 0) {
        return 0;
      }
      if (hitEntry != null) {
        int remaining = hitEntry.data.length - hitOffset;
        if (remaining <= 0) {
          return C.RESULT_END_OF_INPUT;
        }
        int toRead = Math.min(length, remaining);
        System.arraycopy(hitEntry.data, hitOffset, buffer, offset, toRead);
        hitOffset += toRead;
        return toRead;
      }
      if (!directOpened) {
        throw new IllegalStateException("DataSource is not open");
      }
      try {
        int bytesRead = direct.read(buffer, offset, length);
        if (captureBuffer != null && !captureAbandoned) {
          if (bytesRead == C.RESULT_END_OF_INPUT) {
            commitCapture();
          } else if (bytesRead > 0) {
            if (captureBuffer.size() + bytesRead > MAX_ENTRY_BYTES) {
              abandonCapture();
            } else {
              captureBuffer.write(buffer, offset, bytesRead);
            }
          }
        }
        return bytesRead;
      } catch (IOException e) {
        abandonCapture();
        throw e;
      }
    }

    @Nullable
    @Override
    public Uri getUri() {
      if (hitEntry != null) {
        return hitUri;
      }
      return directOpened ? direct.getUri() : null;
    }

    @NonNull
    @Override
    public Map<String, List<String>> getResponseHeaders() {
      if (hitEntry != null) {
        return hitEntry.responseHeaders;
      }
      return directOpened ? direct.getResponseHeaders() : Collections.emptyMap();
    }

    @Override
    public void close() throws IOException {
      boolean shouldCloseDirect = directOpened;
      resetState();
      if (shouldCloseDirect) {
        direct.close();
      }
    }

    private void commitCapture() {
      String key = captureKey;
      Uri requestUri = captureRequestUri;
      ByteArrayOutputStream buffer = captureBuffer;
      captureBuffer = null;
      if (key == null || requestUri == null || buffer == null) {
        return;
      }
      long nowMs = clock.currentTimeMillis();
      long ttlMs = computeTtlMs(requestUri, nowMs);
      if (ttlMs <= 0L) {
        return;
      }
      Uri resolved = direct.getUri();
      Entry entry =
          new Entry(
              buffer.toByteArray(),
              resolved != null ? resolved : requestUri,
              copyHeaders(direct.getResponseHeaders()),
              nowMs + ttlMs);
      putEntry(key, entry);
    }

    private void abandonCapture() {
      captureAbandoned = true;
      captureBuffer = null;
    }

    private void resetState() {
      hitEntry = null;
      hitUri = null;
      hitOffset = 0;
      directOpened = false;
      captureKey = null;
      captureRequestUri = null;
      captureBuffer = null;
      captureAbandoned = false;
    }
  }
}
