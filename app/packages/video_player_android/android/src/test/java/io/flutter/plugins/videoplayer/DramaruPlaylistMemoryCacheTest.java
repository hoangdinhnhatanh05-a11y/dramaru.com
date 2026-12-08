package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;
import static org.junit.Assert.fail;

import android.net.Uri;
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
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicLong;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

@RunWith(RobolectricTestRunner.class)
@OptIn(markerClass = UnstableApi.class)
public class DramaruPlaylistMemoryCacheTest {

  private static final class FakeDataSource implements DataSource {
    private byte[] payload;
    private boolean reportLengthUnset;
    private boolean failMidRead;
    private Map<String, List<String>> responseHeaders = Collections.emptyMap();

    int openCount;
    int closeCount;
    @Nullable private Uri currentUri;
    private int offset;
    private boolean opened;

    FakeDataSource(byte[] payload) {
      this.payload = payload;
    }

    FakeDataSource setPayload(byte[] payload) {
      this.payload = payload;
      return this;
    }

    FakeDataSource setReportLengthUnset(boolean reportLengthUnset) {
      this.reportLengthUnset = reportLengthUnset;
      return this;
    }

    FakeDataSource setFailMidRead(boolean failMidRead) {
      this.failMidRead = failMidRead;
      return this;
    }

    FakeDataSource setResponseHeaders(Map<String, List<String>> responseHeaders) {
      this.responseHeaders = responseHeaders;
      return this;
    }

    @Override
    public void addTransferListener(@NonNull TransferListener transferListener) {}

    @Override
    public long open(@NonNull DataSpec dataSpec) {
      openCount++;
      opened = true;
      currentUri = dataSpec.uri;
      offset = 0;
      return reportLengthUnset ? C.LENGTH_UNSET : payload.length;
    }

    @Override
    public int read(@NonNull byte[] buffer, int destOffset, int length) throws IOException {
      if (!opened) {
        throw new IllegalStateException("not open");
      }
      if (offset >= payload.length) {
        return C.RESULT_END_OF_INPUT;
      }
      if (failMidRead && offset > 0) {
        throw new IOException("simulated mid-stream failure");
      }
      int chunk = Math.min(length, Math.min(1024, payload.length - offset));
      System.arraycopy(payload, offset, buffer, destOffset, chunk);
      offset += chunk;
      return chunk;
    }

    @Nullable
    @Override
    public Uri getUri() {
      return opened ? currentUri : null;
    }

    @NonNull
    @Override
    public Map<String, List<String>> getResponseHeaders() {
      return opened ? responseHeaders : Collections.emptyMap();
    }

    @Override
    public void close() {
      if (opened) {
        opened = false;
        closeCount++;
      }
    }
  }

  private static byte[] readAll(DataSource ds, DataSpec spec) throws IOException {
    ds.open(spec);
    try {
      ByteArrayOutputStream out = new ByteArrayOutputStream();
      byte[] buf = new byte[512];
      int n;
      while ((n = ds.read(buf, 0, buf.length)) != C.RESULT_END_OF_INPUT) {
        out.write(buf, 0, n);
      }
      return out.toByteArray();
    } finally {
      ds.close();
    }
  }

  @Test
  public void eligibilityMatchesFullGetPlaylistsAndSubtitlesOnly() {
    DataSpec m3u8 =
        new DataSpec.Builder()
            .setUri(
                Uri.parse(
                    "https://api.dramaru.com/functions/v1/hls/abc/master.m3u8?exp=1700000600&sig=deadbeef"))
            .build();
    DataSpec upperM3u8 =
        new DataSpec.Builder()
            .setUri(Uri.parse("http://video.dramaru.com/a/001/INDEX.M3U8"))
            .build();
    DataSpec vtt =
        new DataSpec.Builder()
            .setUri(Uri.parse("https://video.dramaru.com/a/001/sub-ru.vtt?md5=x&expires=1"))
            .build();

    assertTrue(DramaruPlaylistMemoryCache.isEligible(m3u8));
    assertTrue(DramaruPlaylistMemoryCache.isEligible(upperM3u8));
    assertTrue(DramaruPlaylistMemoryCache.isEligible(vtt));

    // Ineligible: null, .mp4, Range (position > 0 or explicit length), POST, non-HTTP schemes.
    assertFalse(DramaruPlaylistMemoryCache.isEligible(null));

    DataSpec mp4 =
        new DataSpec.Builder()
            .setUri(Uri.parse("https://video.dramaru.com/a/001/seg0.mp4"))
            .build();
    assertFalse(DramaruPlaylistMemoryCache.isEligible(mp4));

    DataSpec rangePosition =
        new DataSpec.Builder()
            .setUri(Uri.parse("https://api.dramaru.com/functions/v1/hls/abc/master.m3u8"))
            .setPosition(10)
            .build();
    assertFalse(DramaruPlaylistMemoryCache.isEligible(rangePosition));

    DataSpec rangeLength =
        new DataSpec.Builder()
            .setUri(Uri.parse("https://api.dramaru.com/functions/v1/hls/abc/master.m3u8"))
            .setLength(128)
            .build();
    assertFalse(DramaruPlaylistMemoryCache.isEligible(rangeLength));

    DataSpec post =
        new DataSpec.Builder()
            .setUri(Uri.parse("https://api.dramaru.com/functions/v1/hls/abc/master.m3u8"))
            .setHttpMethod(DataSpec.HTTP_METHOD_POST)
            .build();
    assertFalse(DramaruPlaylistMemoryCache.isEligible(post));

    DataSpec fileScheme =
        new DataSpec.Builder().setUri(Uri.parse("file:///sdcard/playlist.m3u8")).build();
    assertFalse(DramaruPlaylistMemoryCache.isEligible(fileScheme));

    DataSpec assetScheme =
        new DataSpec.Builder().setUri(Uri.parse("asset:///playlist.vtt")).build();
    assertFalse(DramaruPlaylistMemoryCache.isEligible(assetScheme));
  }

  @Test
  public void secondReadServesFromRamWithinTtlAndRefetchesAfterExpiry() throws IOException {
    AtomicLong nowMs = new AtomicLong(1_700_000_000_000L);
    DramaruPlaylistMemoryCache cache = new DramaruPlaylistMemoryCache(nowMs::get);

    byte[] v1 = "#EXTM3U\n#EXT-X-VERSION:7\nv1\n".getBytes(StandardCharsets.UTF_8);
    byte[] v2 = "#EXTM3U\n#EXT-X-VERSION:7\nv2\n".getBytes(StandardCharsets.UTF_8);

    Map<String, List<String>> headers = new HashMap<>();
    headers.put("Content-Type", Collections.singletonList("application/vnd.apple.mpegurl"));

    FakeDataSource upstream = new FakeDataSource(v1).setResponseHeaders(headers);
    DataSpec spec =
        new DataSpec.Builder()
            .setUri(Uri.parse("https://video.dramaru.com/a/001/sub-ru.vtt"))
            .build();

    // First read: miss -> populates RAM cache with DEFAULT_TTL_MS (180s).
    DataSource ds1 = cache.wrap(upstream);
    assertArrayEquals(v1, readAll(ds1, spec));
    assertEquals(1, upstream.openCount);
    assertEquals(1, upstream.closeCount);

    // Second read within TTL: RAM hit -> 0 additional upstream calls, headers & URI preserved.
    nowMs.addAndGet(179_999L);
    upstream.setPayload(v2);
    DataSource ds2 = cache.wrap(upstream);
    long openedLen = ds2.open(spec);
    assertEquals(v1.length, openedLen);
    assertEquals(spec.uri, ds2.getUri());
    assertEquals(
        Collections.singletonList("application/vnd.apple.mpegurl"),
        ds2.getResponseHeaders().get("Content-Type"));
    ByteArrayOutputStream hitOut = new ByteArrayOutputStream();
    byte[] buf = new byte[16];
    int n;
    while ((n = ds2.read(buf, 0, buf.length)) != C.RESULT_END_OF_INPUT) {
      hitOut.write(buf, 0, n);
    }
    ds2.close();

    assertArrayEquals(v1, hitOut.toByteArray());
    assertEquals(1, upstream.openCount);
    assertEquals(1, upstream.closeCount);

    // Advance past expiresAtMs: cache expired -> re-fetches upstream (v2).
    nowMs.addAndGet(1L);
    DataSource ds3 = cache.wrap(upstream);
    assertArrayEquals(v2, readAll(ds3, spec));
    assertEquals(2, upstream.openCount);
  }

  @Test
  public void respectsExpQueryParamTtlCapAndSafetyMargin() throws IOException {
    long baseSec = 1_700_000_000L;
    AtomicLong nowMs = new AtomicLong(baseSec * 1000L);

    // No exp -> DEFAULT_TTL_MS (180s).
    assertEquals(
        DramaruPlaylistMemoryCache.DEFAULT_TTL_MS,
        DramaruPlaylistMemoryCache.computeTtlMs(
            Uri.parse("https://video.dramaru.com/a/001/master.m3u8"), nowMs.get()));

    // Far future exp (+600s) -> capped at MAX_TTL_MS (300s).
    assertEquals(
        DramaruPlaylistMemoryCache.MAX_TTL_MS,
        DramaruPlaylistMemoryCache.computeTtlMs(
            Uri.parse(
                "https://api.dramaru.com/functions/v1/hls/abc/master.m3u8?exp=" + (baseSec + 600)),
            nowMs.get()));

    // Mid-range exp (+120s) -> 120s - 30s safety margin = 90s.
    assertEquals(
        90_000L,
        DramaruPlaylistMemoryCache.computeTtlMs(
            Uri.parse(
                "https://api.dramaru.com/functions/v1/hls/abc/master.m3u8?exp=" + (baseSec + 120)),
            nowMs.get()));

    // Expiring within 30s (+30s and +15s) -> <= 0, must NOT be cached.
    assertEquals(
        0L,
        DramaruPlaylistMemoryCache.computeTtlMs(
            Uri.parse(
                "https://api.dramaru.com/functions/v1/hls/abc/master.m3u8?exp=" + (baseSec + 30)),
            nowMs.get()));
    assertTrue(
        DramaruPlaylistMemoryCache.computeTtlMs(
                Uri.parse(
                    "https://api.dramaru.com/functions/v1/hls/abc/master.m3u8?exp="
                        + (baseSec + 15)),
                nowMs.get())
            < 0L);

    // Verify end-to-end: expiring within 30s skips RAM cache.
    DramaruPlaylistMemoryCache cache = new DramaruPlaylistMemoryCache(nowMs::get);
    byte[] body = "#EXTM3U\n".getBytes(StandardCharsets.UTF_8);
    FakeDataSource upstream = new FakeDataSource(body);
    DataSpec expiringSoonSpec =
        new DataSpec.Builder()
            .setUri(
                Uri.parse(
                    "https://api.dramaru.com/functions/v1/hls/abc/master.m3u8?exp="
                        + (baseSec + 25)))
            .build();

    assertArrayEquals(body, readAll(cache.wrap(upstream), expiringSoonSpec));
    assertArrayEquals(body, readAll(cache.wrap(upstream), expiringSoonSpec));
    assertEquals(2, upstream.openCount);

    // Verify end-to-end: exp +120s caches for 90s then expires.
    DataSpec midExpSpec =
        new DataSpec.Builder()
            .setUri(
                Uri.parse(
                    "https://api.dramaru.com/functions/v1/hls/abc/master.m3u8?exp="
                        + (baseSec + 120)))
            .build();
    upstream.openCount = 0;
    assertArrayEquals(body, readAll(cache.wrap(upstream), midExpSpec));
    nowMs.addAndGet(89_999L);
    assertArrayEquals(body, readAll(cache.wrap(upstream), midExpSpec));
    assertEquals(1, upstream.openCount);

    nowMs.addAndGet(1L);
    assertArrayEquals(body, readAll(cache.wrap(upstream), midExpSpec));
    assertEquals(2, upstream.openCount);
  }

  @Test
  public void skipsOversizedEntries() throws IOException {
    AtomicLong nowMs = new AtomicLong(1_700_000_000_000L);
    DramaruPlaylistMemoryCache cache = new DramaruPlaylistMemoryCache(nowMs::get);

    byte[] oversized = new byte[DramaruPlaylistMemoryCache.MAX_ENTRY_BYTES + 1];
    Arrays.fill(oversized, (byte) 'a');

    // Case 1: Known content length > 256 KB.
    FakeDataSource knownLenUpstream = new FakeDataSource(oversized);
    DataSpec spec1 =
        new DataSpec.Builder()
            .setUri(Uri.parse("https://video.dramaru.com/a/001/huge-known.m3u8"))
            .build();
    assertArrayEquals(oversized, readAll(cache.wrap(knownLenUpstream), spec1));
    assertArrayEquals(oversized, readAll(cache.wrap(knownLenUpstream), spec1));
    assertEquals(2, knownLenUpstream.openCount);

    // Case 2: Chunked/unknown content length exceeding 256 KB during streaming.
    FakeDataSource chunkedUpstream = new FakeDataSource(oversized).setReportLengthUnset(true);
    DataSpec spec2 =
        new DataSpec.Builder()
            .setUri(Uri.parse("https://video.dramaru.com/a/001/huge-chunked.vtt"))
            .build();
    assertArrayEquals(oversized, readAll(cache.wrap(chunkedUpstream), spec2));
    assertArrayEquals(oversized, readAll(cache.wrap(chunkedUpstream), spec2));
    assertEquals(2, chunkedUpstream.openCount);
  }

  @Test
  public void skipsPartialAndAbortedReads() throws IOException {
    AtomicLong nowMs = new AtomicLong(1_700_000_000_000L);
    DramaruPlaylistMemoryCache cache = new DramaruPlaylistMemoryCache(nowMs::get);

    byte[] payload = new byte[4096];
    Arrays.fill(payload, (byte) 'x');

    // Case 1: Closed early before EOF.
    FakeDataSource earlyCloseUpstream = new FakeDataSource(payload);
    DataSpec spec1 =
        new DataSpec.Builder()
            .setUri(Uri.parse("https://video.dramaru.com/a/001/partial.m3u8"))
            .build();
    DataSource dsPartial = cache.wrap(earlyCloseUpstream);
    dsPartial.open(spec1);
    byte[] smallBuf = new byte[128];
    assertTrue(dsPartial.read(smallBuf, 0, smallBuf.length) > 0);
    dsPartial.close(); // closed before EOF

    // Subsequent full read must hit upstream again (not cached).
    assertArrayEquals(payload, readAll(cache.wrap(earlyCloseUpstream), spec1));
    assertEquals(2, earlyCloseUpstream.openCount);

    // Case 2: IOException mid-read.
    FakeDataSource failingUpstream = new FakeDataSource(payload).setFailMidRead(true);
    DataSpec spec2 =
        new DataSpec.Builder()
            .setUri(Uri.parse("https://video.dramaru.com/a/001/failed.m3u8"))
            .build();
    DataSource dsFail = cache.wrap(failingUpstream);
    dsFail.open(spec2);
    try {
      byte[] buf = new byte[1024];
      while (dsFail.read(buf, 0, buf.length) != C.RESULT_END_OF_INPUT) {
        // loop until simulated IOException
      }
      fail("Expected IOException");
    } catch (IOException expected) {
      // expected
    } finally {
      dsFail.close();
    }

    // Subsequent read after recovery must hit upstream again.
    failingUpstream.setFailMidRead(false);
    assertArrayEquals(payload, readAll(cache.wrap(failingUpstream), spec2));
    assertEquals(2, failingUpstream.openCount);
  }

  @Test
  public void evictsLeastRecentlyUsedEntriesWhenBoundedCapacityExceeded() throws IOException {
    AtomicLong nowMs = new AtomicLong(1_700_000_000_000L);
    DramaruPlaylistMemoryCache cache = new DramaruPlaylistMemoryCache(nowMs::get, 2);

    byte[] body = "#EXTM3U\n".getBytes(StandardCharsets.UTF_8);
    FakeDataSource upstream = new FakeDataSource(body);
    DataSpec specA =
        new DataSpec.Builder().setUri(Uri.parse("https://video.dramaru.com/a.m3u8")).build();
    DataSpec specB =
        new DataSpec.Builder().setUri(Uri.parse("https://video.dramaru.com/b.m3u8")).build();
    DataSpec specC =
        new DataSpec.Builder().setUri(Uri.parse("https://video.dramaru.com/c.m3u8")).build();

    // Populate A and B.
    readAll(cache.wrap(upstream), specA);
    readAll(cache.wrap(upstream), specB);
    assertEquals(2, upstream.openCount);

    // Touch A so B becomes least-recently-used.
    readAll(cache.wrap(upstream), specA);
    assertEquals(2, upstream.openCount);

    // Insert C -> evicts B.
    readAll(cache.wrap(upstream), specC);
    assertEquals(3, upstream.openCount);

    // A still hits RAM, B misses and re-fetches.
    readAll(cache.wrap(upstream), specA);
    assertEquals(3, upstream.openCount);

    readAll(cache.wrap(upstream), specB);
    assertEquals(4, upstream.openCount);
  }
}
