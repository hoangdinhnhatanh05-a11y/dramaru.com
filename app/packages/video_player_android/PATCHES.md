# DramaRU patches to `video_player_android`

- **Upstream version:** `video_player_android` `2.12.2` (Media3 `1.9.2`)
- **Wired via:** `dependency_overrides.video_player_android` in `app/pubspec.yaml`

## Added files

- `android/src/main/java/io/flutter/plugins/videoplayer/DramaruHttpClient.java`:
  Thread-safe singleton `OkHttpClient` with a shared HTTP/2 connection pool (`ConnectionPool(8, 5 min)`, `connectTimeout = 6s`, `readTimeout = 8s`, redirects enabled, zero unsolicited network calls for 152-ФЗ compliance) and `OkHttpDataSource.Factory` helper.
- `android/src/main/java/io/flutter/plugins/videoplayer/DramaruCachePolicy.java`:
  Pure-Java cache eligibility and canonical key normalizer. Strips rotating CDN `?md5=&expires=` query parameters into `dramaru:v1:<authority><path>` and excludes `.m3u8` playlists, `.vtt` subtitles, `/functions/v1/` endpoints, and non-HTTP(S) URIs from disk caching.
- `android/src/main/java/io/flutter/plugins/videoplayer/DramaruPlaylistMemoryCache.java`:
  RAM-only thread-safe bounded LRU TTL cache (`MAX_ENTRIES = 64`, `MAX_ENTRY_BYTES = 256 KiB`) for full HTTP(S) GET `.m3u8` playlists and `.vtt` subtitles. Respects signed `?exp=` query parameters with a 30s safety margin capped at 300s (180s default when unsigned) and never writes playlists to disk.
- `android/src/main/java/io/flutter/plugins/videoplayer/DramaruMediaCache.java`:
  Singleton Media3 `SimpleCache` (`LeastRecentlyUsedCacheEvictor`, `StandaloneDatabaseProvider`) with background daemon warmup (`warmAsync`) and a routing `DataSource.Factory` that serves disk-cacheable segments via `SimpleCache`, routes non-disk-cacheable requests through `DramaruPlaylistMemoryCache`, and falls back cleanly if disk cache initialization fails.
- `android/src/main/java/io/flutter/plugins/videoplayer/DramaruLoadControl.java`:
  `LoadControl` wrapper around Media3 `DefaultLoadControl` for faster initial playback startup and capped standby prebuffering when `!playWhenReady`.
- `android/src/test/java/io/flutter/plugins/videoplayer/DramaruCachePolicyTest.java`:
  JUnit 4 unit tests covering canonical CDN keys, playlist/VTT/Edge Function exclusion, local schemes, unsigned URLs, and malformed inputs.
- `android/src/test/java/io/flutter/plugins/videoplayer/DramaruPlaylistMemoryCacheTest.java`:
  Robolectric JUnit 4 unit tests covering eligibility, RAM TTL hit/expiry, `?exp=` TTL cap and safety margin, oversized entry skipping, partial/failed read skipping, and LRU eviction.

## Modified upstream files

- `android/src/main/java/io/flutter/plugins/videoplayer/HttpVideoAsset.java`:
  Uses `DramaruHttpClient.createDataSourceFactory(...)` wrapped with `DefaultDataSource.Factory` and `DramaruMediaCache.wrap(context, upstream)` in `getMediaSourceFactory(Context)` while preserving the `@VisibleForTesting` overload for upstream unit tests.
- `android/src/main/java/io/flutter/plugins/videoplayer/VideoPlayerPlugin.java`:
  Calls `DramaruMediaCache.warmAsync(binding.getApplicationContext())` in `onAttachedToEngine` to initialize the disk `SimpleCache` index off the main thread.
- `android/src/main/java/io/flutter/plugins/videoplayer/texture/TextureVideoPlayer.java`:
  Always configures `builder.setLoadControl(DramaruLoadControl.create(options.backBufferDurationMs))` while preserving negative `backBufferDurationMs` validation.
- `android/src/main/java/io/flutter/plugins/videoplayer/platformview/PlatformViewVideoPlayer.java`:
  Same `DramaruLoadControl` wiring as `TextureVideoPlayer`.
- `android/build.gradle.kts`:
  Adds explicit `androidx.media3:media3-datasource`, `androidx.media3:media3-datasource-okhttp`, and `androidx.media3:media3-database` dependencies matching `exoplayerVersion` (`1.9.2`), and sets `lint.checkReleaseBuilds = false` (matching `.pub-cache` plugin behavior so AGP 9.1 Built-in Kotlin `lintVitalAnalyzeRelease` does not crash on `Messages.kt`).

## Tuned constants

| Constant | Value | Location |
|---|---|---|
| HTTP connection pool | `8` idle connections, `5 min` keep-alive | `DramaruHttpClient.java` |
| HTTP connect / read timeout | `6 s` / `8 s` | `DramaruHttpClient.java` |
| Disk cache directory | `<cacheDir>/dramaru_video` | `DramaruMediaCache.java` |
| Disk cache max size | `256 MiB` (`256L << 20`) | `DramaruMediaCache.java` |
| RAM playlist cache max entries / entry size | `64` entries / `256 KiB` | `DramaruPlaylistMemoryCache.java` |
| RAM playlist cache default / max TTL / `exp` safety margin | `180 s` / `300 s` / `30 s` | `DramaruPlaylistMemoryCache.java` |
| `MIN_BUFFER_MS` | `10000 ms` | `DramaruLoadControl.java` |
| `MAX_BUFFER_MS` | `20000 ms` | `DramaruLoadControl.java` |
| `BUFFER_FOR_PLAYBACK_MS` | `350 ms` | `DramaruLoadControl.java` |
| `BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS` | `1000 ms` | `DramaruLoadControl.java` |
| `STANDBY_MAX_BUFFER_US` (`!playWhenReady`) | `2.5 s` (`2_500_000L` us) | `DramaruLoadControl.java` |

## Upgrading `video_player_android`

1. Re-copy the new upstream `video_player_android` files (`LICENSE`, `AUTHORS`, `CHANGELOG.md`, `README.md`, `pubspec.yaml`, `lib/`, `android/build.gradle.kts`, `android/settings.gradle.kts`, `android/lint-baseline.xml`, `android/src/main/`) into `app/packages/video_player_android/`.
2. Re-apply the 5 upstream file edits (`HttpVideoAsset.java`, `VideoPlayerPlugin.java`, `TextureVideoPlayer.java`, `PlatformViewVideoPlayer.java`, `android/build.gradle.kts`) and keep the `Dramaru*` files + `PATCHES.md`. Verify `DramaruLoadControl` still delegates every method overridden by the new Media3 `DefaultLoadControl`.
3. Re-run the unit tests:
   ```bash
   cd app/android && ./gradlew :video_player_android:testDebugUnitTest
   ```
4. Re-verify `flutter analyze --no-pub`, `flutter test --no-pub`, and an Android profile build.
