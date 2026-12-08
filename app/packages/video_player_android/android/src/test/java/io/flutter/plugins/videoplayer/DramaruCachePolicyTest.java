package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotEquals;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public class DramaruCachePolicyTest {
  @Test
  public void signedCdnUrlProducesCanonicalKeyAcrossRotations() {
    String url1 = "https://video.dramaru.com/a/001/abc/video.mp4?md5=aaa&expires=1700000000";
    String url2 = "https://VIDEO.DRAMARU.COM/a/001/abc/video.mp4?md5=bbb&expires=1700000600";
    String other = "https://video.dramaru.com/a/002/def/video.mp4?md5=aaa&expires=1700000000";

    assertEquals("dramaru:v1:video.dramaru.com/a/001/abc/video.mp4", DramaruCachePolicy.cacheKey(url1));
    assertEquals(DramaruCachePolicy.cacheKey(url1), DramaruCachePolicy.cacheKey(url2));
    assertNotEquals(DramaruCachePolicy.cacheKey(url1), DramaruCachePolicy.cacheKey(other));
  }

  @Test
  public void signedCdnMediaIsCacheable() {
    assertTrue(
        DramaruCachePolicy.shouldCache(
            "https://video.dramaru.com/a/001/abc/video.mp4?md5=x&expires=1"));
  }

  @Test
  public void playlistsSubtitlesAndEdgeFunctionsAreNotCacheable() {
    assertFalse(
        DramaruCachePolicy.shouldCache(
            "https://api.dramaru.com/functions/v1/hls/11111111-2222-3333-4444-555555555555/master.m3u8?exp=1&sig=abcdef0123456789abcdef"));
    assertFalse(
        DramaruCachePolicy.shouldCache("https://video.dramaru.com/a/001/abc/VIDEO.M3U8"));
    assertFalse(
        DramaruCachePolicy.shouldCache("https://video.dramaru.com/a/001/abc/sub-ru.vtt"));
    assertFalse(
        DramaruCachePolicy.shouldCache(
            "https://api.dramaru.com/functions/v1/hls/11111111-2222-3333-4444-555555555555/segment.mp4"));
  }

  @Test
  public void nonHttpSchemesAreNotCacheable() {
    assertFalse(DramaruCachePolicy.shouldCache("asset:///x.mp4"));
    assertFalse(DramaruCachePolicy.shouldCache("file:///x.mp4"));
  }

  @Test
  public void unsignedOrPartiallySignedUrlsKeepFullUrlAsKey() {
    String unsigned = "https://video.dramaru.com/a/001/abc/video.mp4";
    String md5Only = "https://video.dramaru.com/a/001/abc/video.mp4?md5=only";

    assertEquals(unsigned, DramaruCachePolicy.cacheKey(unsigned));
    assertEquals(md5Only, DramaruCachePolicy.cacheKey(md5Only));
  }

  @Test
  public void garbageAndNullInputsFailSafely() {
    assertFalse(DramaruCachePolicy.shouldCache(null));
    assertFalse(DramaruCachePolicy.shouldCache(""));
    assertFalse(DramaruCachePolicy.shouldCache(":::not a uri:::"));
    assertFalse(DramaruCachePolicy.shouldCache("http://[bad host]/video.mp4"));

    String garbage = ":::not a uri:::";
    assertEquals(garbage, DramaruCachePolicy.cacheKey(garbage));
  }
}
