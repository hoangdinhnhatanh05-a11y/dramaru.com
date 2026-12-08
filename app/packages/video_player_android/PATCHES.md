# DramaRU patches to `video_player_android`

- **Upstream version:** `video_player_android` `2.12.2` (Media3 `1.9.2`)
- **Wired via:** `dependency_overrides.video_player_android` in `app/pubspec.yaml`

## Added files

- `android/src/main/java/io/flutter/plugins/videoplayer/DramaruCachePolicy.java`:
  Pure-Java cache eligibility and canonical key normalizer. Strips rotating CDN `?md5=&expires=` query parameters into `dramaru:v1:<authority><path>` and excludes `.m3u8` playlists, `.vtt` subtitles, `/functions/v1/` endpoints, and non-HTTP(S) URIs from disk caching.
- `android/src/main/java/io/flutter/plugins/videoplayer/DramaruMediaCache.java`:
  Singleton Media3 `SimpleCache` (`LeastRecentlyUsedCacheEvictor`, `StandaloneDatabaseProvider`) wrapped in a routing `DataSource.Factory` that bypasses the cache for non-cacheable URLs (such as HLS playlists) and falls back cleanly if cache initialization fails.
- `android/src/main/java/io/flutter/plugins/videoplayer/DramaruLoadControl.java`:
  `LoadControl` wrapper around Media3 `DefaultLoadControl` for faster initial playback startup and capped standby prebuffering when `!playWhenReady`.
- `android/src/test/java/io/flutter/plugins/videoplayer/DramaruCachePolicyTest.java`:
  JUnit 4 unit tests covering canonical CDN keys, playlist/VTT/Edge Function exclusion, local schemes, unsigned URLs, and malformed inputs.

## Modified upstream files

- `android/src/main/java/io/flutter/plugins/videoplayer/HttpVideoAsset.java`:
  Wraps `DefaultDataSource.Factory` with `DramaruMediaCache.wrap(context, upstream)`.
- `android/src/main/java/io/flutter/plugins/videoplayer/texture/TextureVideoPlayer.java`:
  Always configures `builder.setLoadControl(DramaruLoadControl.create(options.backBufferDurationMs))` while preserving negative `backBufferDurationMs` validation.
- `android/src/main/java/io/flutter/plugins/videoplayer/platformview/PlatformViewVideoPlayer.java`:
  Same `DramaruLoadControl` wiring as `TextureVideoPlayer`.
- `android/build.gradle.kts`:
  Adds explicit `androidx.media3:media3-datasource` and `androidx.media3:media3-database` dependencies matching `exoplayerVersion` (`1.9.2`).

## Tuned constants

| Constant | Value | Location |
|---|---|---|
| Disk cache directory | `<cacheDir>/dramaru_video` | `DramaruMediaCache.java` |
| Disk cache max size | `256 MiB` (`256L << 20`) | `DramaruMediaCache.java` |
| `MIN_BUFFER_MS` | `15000 ms` | `DramaruLoadControl.java` |
| `MAX_BUFFER_MS` | `30000 ms` | `DramaruLoadControl.java` |
| `BUFFER_FOR_PLAYBACK_MS` | `500 ms` | `DramaruLoadControl.java` |
| `BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS` | `1500 ms` | `DramaruLoadControl.java` |
| `STANDBY_MAX_BUFFER_US` (`!playWhenReady`) | `6 s` (`6_000_000L` us) | `DramaruLoadControl.java` |

## Upgrading `video_player_android`

1. Re-copy the new upstream `video_player_android` files (`LICENSE`, `AUTHORS`, `CHANGELOG.md`, `README.md`, `pubspec.yaml`, `lib/`, `android/build.gradle.kts`, `android/settings.gradle.kts`, `android/lint-baseline.xml`, `android/src/main/`) into `app/packages/video_player_android/`.
2. Re-apply the 4 upstream file edits (`HttpVideoAsset.java`, `TextureVideoPlayer.java`, `PlatformViewVideoPlayer.java`, `android/build.gradle.kts`) and keep the 4 `Dramaru*` files + `PATCHES.md`. Verify `DramaruLoadControl` still delegates every method overridden by the new Media3 `DefaultLoadControl`.
3. Re-run the unit test:
   ```bash
   cd app/android && ./gradlew :video_player_android:testDebugUnitTest --tests 'io.flutter.plugins.videoplayer.DramaruCachePolicyTest'
   ```
4. Re-verify `flutter analyze --no-pub`, `flutter test --no-pub`, and an Android profile build.
