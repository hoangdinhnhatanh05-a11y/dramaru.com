# Video Feed Optimization — Feasibility Audit Report

> **Audit Scope & Methodology Note:**
> - **Branch / Mode:** `dev` — strictly read-only codebase and infrastructure audit (no source code, dependencies, or production configurations were modified).
> - **Audit Brief Location:** `VIDEO_FEED_OPTIMIZATION_AUDIT.md` did not exist in the repository; the audit specification was located in the untracked file `VIDEO_FEED_FEASIBILITY_REPORT.md`, which this report replaces per the task specification.
> - **Evidence Discipline:** Runtime execution on Android/iOS could not be performed on this Windows host (`flutter` and `dart` SDKs are not installed and no mobile simulator/device is attached). Consequently, **measured** static codebase/infrastructure facts are strictly separated from **estimated** performance ranges and **unknown** runtime metrics.

---

## 1. Executive Summary

**Preliminary Verdict:** **Feasible with architectural changes.**  
DramaRU's existing Flutter mobile application (`app/`, package `phim_ngan_ai`) and Russian-hosted delivery stack (self-hosted Supabase + Yandex Object Storage + Yandex Cloud CDN) already provide vertical `PageView.builder` video feeds, `1`-ahead player pre-initialization, H.264/AAC media compatibility with hardware decoding, signed CDN URLs with HTTP Range support, and `faststart` MP4 / fMP4 HLS packaging. However, delivering consistent TikTok-like near-instant transitions (**`< 200 ms` swipe-to-first-frame, `0 ms` black frame, stable RAM during long scrolling**) is **not achievable** with the current player lifecycle, HLS startup chain, cache design, and widget rebuild patterns without targeted architectural upgrades.

### Current Architecture Strengths
- **Vertical Swipe UX Already Implemented on Mobile:** Both discovery (`FeedView` in `app/lib/src/solutions/minidrama/pages/feed.dart`) and series episode playback (`VerticalPlayer` in `app/lib/src/solutions/minidrama/widgets/drama_player/vertical_player.dart`) already use `PageView.builder(scrollDirection: Axis.vertical)`.
- **Pre-Initialization Hook Exists:** `PlayerController.focusOn(int index, {int keep = 1})` (`app/lib/src/solutions/minidrama/video_sdk/player_controller.dart`) already separates `VideoController.init()` (prepare player ahead of time) from `VideoController.play()`, keeping native resources within a sliding window (`|i - index| <= 1`).
- **CDN & Codec Foundation Ready for Fast-Start:** Yandex Cloud CDN (`video.dramaru.com`) supports HTTP Range requests, caches immutable S3 objects (`Cache-Control: public, max-age=2592000, immutable`), ignores query strings in the CDN cache key, and uses Large File Segmentation for `> 10 MB` files (`docs/video-pipeline.md`). Legacy MP4s use `H.264 High@L4.0`, `yuv420p`, `2s` forced keyframes, and `-movflags +faststart` (`backend/scripts/prepare-videos.sh`).
- **Ten-Minute Signed URL Bucketing:** Both legacy CDN URLs (`backend/supabase/migrations/20261024000100_cdn_signed_urls.sql`) and dubbed HLS URLs (`backend/supabase/migrations/20261202000100_multilang_hls.sql`) quantize expirations (`ceil((now + ttl) / 600) * 600`), reducing URL churn within short sessions.
- **Native Hardware Acceleration Baseline:** Android (`video_player_android` / Media3 ExoPlayer, `hardwareAccelerated="true"`, no `FLAG_SECURE`) and iOS (`video_player_avfoundation` / `AVPlayer` with VideoToolbox + ProMotion 120Hz `CADisableMinimumFrameDurationOnPhone = true`) support hardware-accelerated H.264 decoding out of the box.

### Current Architecture Weaknesses
- **No Player Instance Reuse or App-Wide Decoder Budget:** Every episode allocates a fresh `VideoPlayerController.networkUrl(...)` (`video_controller.dart`) and disposes it when evicted. Worse, `DramaChannelView` wraps `FeedView` in `KeepAliveWrapper` (`app/lib/src/solutions/minidrama/pages/drama_channel.dart`), and pushing `DramaPlayerView` only pauses `FeedView` (`PlaybackScope`), leaving **up to 6 native decoders initialized simultaneously** (`3` in feed + `3` in series player).
- **Broken Initial Preload in Discovery Feed:** `FeedView._replaceVideos()` (`feed.dart`) sets index `0` and starts playback, but never calls `_playerController.focusOn(0)`. Video `#2` (`idx = 1`) is not preloaded until the user swipes.
- **3-to-4-Hop Uncached HLS Manifest Waterfall + Post-Init Language Switch:** Dubbed HLS playlists (`master.m3u8`, `video.m3u8`, `audio-<lang>.m3u8`) are generated dynamically per request via Deno Edge Function (`backend/supabase/functions/hls/index.ts`) -> PostgREST -> Postgres with `Cache-Control: private, no-store`, coupled with `6s` fMP4 segments (`deploy/media-sync/sync.mjs`). Non-default audio languages (e.g., `en` instead of `ru`) are switched **after** `player.initialize()` completes (`VideoController._applyLanguage()`), discarding prebuffered default audio and adding an extra manifest + CDN round trip.
- **Zero Video Disk Caching & Missing Image Precache:** Video segments have no local LRU disk cache; swiping beyond `keep = 1` re-fetches from CDN. `CoverImage` (`app/lib/src/widgets/cover_image.dart`) uses plain `NetworkImage` with `Colors.black`, no `cacheWidth`, and no `precacheImage` for upcoming pages.
- **UI Transition & Memory Leaks:** `VerticalVideoPage` (`app/lib/src/solutions/minidrama/widgets/vertical_page/vertical_video_page.dart`) sets `wantKeepAlive => true` (and `VerticalPlayer` double-wraps it in `KeepAliveWrapper`), pinning every scrolled item's Flutter widget subtree forever. Furthermore, `VideoController._onPlayerValue()` triggers full-page rebuilds on every playback tick, `PageView.builder` lacks `allowImplicitScrolling: true`, and `CoverImage` hides immediately on `_didVideoReady = true` before first frame presentation is confirmed.

### Main Technical Limitations
1. **`video_player` Plugin Surface Limitation:** `video_player: 2.14.1` offers **no Dart API** to configure ExoPlayer `LoadControl` / `SimpleCache`, `AVPlayerItem.preferredForwardBufferDuration`, or hot-swap media sources inside an already-allocated native player instance. Achieving buffer tuning and disk caching requires thin native platform extensions (Media3 / `AVPlayer`) or a caching proxy, while maintaining compliance constraints.
2. **Regulatory & Store Guardrails (Non-Negotiable):**
   - **152-FZ (Localization):** Zero foreign runtime hosts or third-party CDNs; all caching/prefetching/proxy endpoints must stay within DramaRU's Russian infra (`api.dramaru.com` / `video.dramaru.com` / on-device).
   - **436-FZ (Age Gating):** `p_include_adult` filtering (`18+` hidden on iPhone; gated elsewhere) must apply strictly before prefetching or caching metadata/media.
   - **App Store 3.1.3(a) (`IOS_READER_MODE=true`):** Purchase UI hiding must remain unaffected by feed player refactors.
3. **Single-Rendition Video (No ABR Ladder):** Neither progressive MP4 (`prepare-videos.sh`) nor dubbed HLS (`hls_playlist()`) provides multi-bitrate variants, limiting true adaptive bitrate switching under slow cellular networks.

---

## 2. Existing Architecture

### 2.1 Actual Technologies Discovered

| Layer | Technology / Dependency (Verified) | Key Details & Constraints | Source Evidence |
|---|---|---|---|
| **Mobile Framework** | Flutter (`Dart ^3.5.4`), package `phim_ngan_ai` | Forked from BytePlus VideoOne; state via `ChangeNotifier`, `ValueNotifier`, `StatefulWidget` (no Riverpod/Bloc/Provider). Unused package: `visibility_detector: ^0.4.0+2`. | `app/pubspec.yaml`, `app/pubspec.lock`, `AGENTS.md` |
| **Mobile Video Engine** | `video_player: ^2.10.0` (locked `2.14.1`) | `video_player_android: 2.12.2` (AndroidX Media3 ExoPlayer), `video_player_avfoundation: 2.12.2` (iOS `AVPlayer`), `video_player_platform_interface: 6.9.0`. No FFmpeg/LibVLC/`media_kit`/`better_player`. | `app/pubspec.yaml`, `app/pubspec.lock` |
| **Mobile HTTP / Persistence / Net** | `supabase_flutter: 2.18.3`, `http: ^1.6.0`, `shared_preferences: ^2.5.3`, `connectivity_plus: 6.1.5`, `wakelock_plus: ^1.2.8` | No `cached_network_image`, no `flutter_cache_manager`. Top-level `http.get` used for VTT; `TimeoutHttpClient` wraps Supabase HTTP client (`15s`). | `app/pubspec.yaml`, `app/pubspec.lock`, `app/lib/src/service/timeout_http_client.dart`, `video_controller.dart` |
| **Web Client** | Vanilla HTML/CSS/ES modules + `hls.js: 1.6.19` + `@supabase/supabase-js: 2.118.0` | **No vertical swipe feed on web.** Static watch page (`/watch/?id=...&ep=...`) with `<video id="video" playsinline controls preload="metadata">`; `enableWorker: false` for CSP; native Safari HLS fallback. | `web/package.json`, `web/src/pages/watch.html`, `web/src/assets/js/watch.js` |
| **Backend & Edge** | Self-hosted Supabase (Postgres 17, PostgREST, Kong, Deno Edge Functions) | `backend/supabase/functions/hls/index.ts` serves playlists/VTT via RPC `public.hls_playlist`. API proxied by Nginx (`http2 on`, `proxy_buffering off`) -> Kong. | `deploy/nginx/templates/dramaru-aliases.conf`, `deploy/nginx/snippets/proxy-kong.conf`, `deploy/volumes/api/kong.yml` |
| **Video Packaging & Storage** | Yandex Object Storage + FFmpeg transcoding/packaging | **Dual pipeline:** (1) Dubbed HLS v7 fMP4 single-file (`-hls_time 6`, stream-copied H.264, AAC 128k, `-16 LUFS`) via `deploy/media-sync/sync.mjs`; (2) Legacy progressive MP4 (`720x1280` H.264 High@L4.0, 2s GOP, `faststart`) via `backend/scripts/prepare-videos.sh`. | `deploy/media-sync/sync.mjs`, `backend/scripts/prepare-videos.sh`, `backend/scripts/upload-videos.mjs` |
| **CDN** | Yandex Cloud CDN (`video.dramaru.com`) | Objects stored with `Cache-Control: public, max-age=2592000, immutable`; CDN ignores query parameters in cache key; Large File Segmentation enabled for `> 10 MB`; signed MD5 URLs (`ttl = 21600s`, 10-min quantized). | `docs/video-pipeline.md`, `backend/supabase/migrations/20261024000100_cdn_signed_urls.sql`, `deploy/media-sync/sync.mjs` |
| **Target Platforms** | Android (Java/Kotlin 17, portrait locked) & iOS `15.0+` (portrait locked, 120Hz ProMotion enabled) | No Android `FLAG_SECURE`; uses `CONTENT_SENSITIVITY_SENSITIVE` (API 35+) and capture protection (`ALLOW_CAPTURE_BY_NONE` / iOS `ScreenCaptureProtection`). | `app/android/app/build.gradle.kts`, `app/android/app/src/main/kotlin/com/dramaru/app/MainActivity.kt`, `app/ios/Runner/Info.plist`, `app/ios/Runner.xcodeproj/project.pbxproj`, `app/ios/Runner/AppDelegate.swift` |

### 2.2 Relevant Source Files and Components

| Area | File Path | Role in Video Feed / Playback | Key Observations |
|---|---|---|---|
| **Discovery Feed UI** | `app/lib/src/solutions/minidrama/pages/feed.dart` | `PageView.builder` vertical discovery feed, pagination, connectivity toast, exposure tracking | `_replaceVideos()` omits `focusOn(0)`; `itemBuilder` calls `controller!.init()`; `loadMore()` triggers at `idx > count - 3` |
| **Channel Shell** | `app/lib/src/solutions/minidrama/pages/drama_channel.dart` | Hosts Recommendations / Feed / My List tabs | Wraps `FeedView` in `KeepAliveWrapper`; leaving for `/drama_player` pauses rather than releases feed players |
| **Feed Data Service** | `app/lib/src/solutions/minidrama/service/feed_service.dart` | Fetches batches of `DEFAULT_FEED_PAGE_SIZE = 10` via `get_personal_feed` | Rolling `_exclude` list capped at 500 IDs; zero disk cache for feed items |
| **Feed Constants** | `app/lib/src/solutions/minidrama/constants/common.dart` | Defines `DEFAULT_FEED_PAGE_SIZE = 10` | Controls RPC batch size |
| **Series Player Route** | `app/lib/src/solutions/minidrama/pages/drama_player.dart` | Hosts `DramaPlayerView` and episode `PlayerController` | Loads full series episode list via `get_drama_list` before playing |
| **Series Swipe UI** | `app/lib/src/solutions/minidrama/widgets/drama_player/vertical_player.dart` | `PageView.builder` episode-by-episode vertical player + auto-advance | Calls `focusOn(curOrder - 1)` on init; calls `setState()` during swipe listener & `pause()` inside `itemBuilder`; double `KeepAlive` |
| **Per-Page Video UI** | `app/lib/src/solutions/minidrama/widgets/vertical_page/vertical_video_page.dart` | Renders video surface, `CoverImage`, spinner, overlay controls, CTA, subtitles button | `wantKeepAlive => true`; full subtree wrapped in `ListenableBuilder(listenable: widget.videoController)` |
| **Player Pool Coordinator** | `app/lib/src/solutions/minidrama/video_sdk/player_controller.dart` | Holds `videoList`, `videoControllers` map, `focusOn(index, keep: 1)` | Sliding window `|i - index| <= 1` keeps up to 3 players; unawaited `release()`; `refreshVideo` fetches full `get_drama_list` |
| **Single Video Wrapper** | `app/lib/src/solutions/minidrama/video_sdk/video_controller.dart` | Wraps `VideoPlayerController.networkUrl`, lifecycle, audio track selection, VTT download, `_PlayView` | Serial post-init chain; `_applyLanguage()` triggers post-init track switch; top-level `http.get` for VTT; `_vttCache` (40 FIFO entries); `_notify()` on every tick |
| **Language Preference** | `app/lib/src/service/media_language_service.dart` | Persists `audioLang` and `subtitleLang` (both default `'ru'`) per user; subtitles are always on | Tracks picked client-side after HLS initialization rather than server-side in manifest |
| **Focus & Screen Scope** | `app/lib/src/service/playback_scope.dart` | Pauses playback on tab switch / route push / background | Calls `pauseAll()`, never releases off-route native decoders |
| **Cover Image Widget** | `app/lib/src/widgets/cover_image.dart` | Renders episode poster behind/over black backdrop | Bare `Image.network` with `Colors.black` background; lacks `cacheWidth` (unlike `app/lib/src/pages/home_page.dart`) |
| **Dead Code** | `app/lib/src/solutions/minidrama/widgets/drama_player/resolution_setting.dart` | Unreferenced BytePlus resolution picker UI | Paired with no-op `VideoController.setCurrentResolution` |
| **HLS Edge Function** | `backend/supabase/functions/hls/index.ts` | Validates HMAC signature (`exp`/`sig`) and returns playlists or VTT from Postgres | Returns `Cache-Control: private, no-store` on every playlist & VTT response |
| **HLS Playlist SQL** | `backend/supabase/migrations/20261202000100_multilang_hls.sql` | Generates `master.m3u8`, `video.m3u8`, `audio-<lang>.m3u8`, `sub-<lang>.vtt` | Emits single video variant (no ABR), marks default lang `DEFAULT=YES`, signs CDN URLs with 10-min rounding |
| **Feed & Drama RPCs** | `backend/supabase/migrations/20261102000100_personal_recommendations.sql`, `20261023000000_init.sql` | `get_personal_feed`, `get_drama_list`, `get_drama_feed` | Feed returns Ep 1 of 10 dramas; `get_drama_list` returns all episodes of 1 drama |
| **Media Packager** | `deploy/media-sync/sync.mjs` | Syncs S3 media -> fMP4 HLS assets -> `episode_media` table | Uses `-hls_time 6` (`6s` segments) and `-c copy` checking only `codec === 'h264'` |
| **Web Watch Player** | `web/src/assets/js/watch.js`, `web/src/pages/watch.html`, `web/src/assets/js/catalog-data.js` | Single `<video>` + `hls.js` episode switcher | Destroys/recreates `Hls` and refetches `loadEpisodes()` on every episode change; `preload="metadata"` |

### 2.3 Current Playback Workflow

#### Dubbed HLS Startup & Swipe Waterfall (Current Behavior)

```mermaid
sequenceDiagram
    autonumber
    participant UI as "FeedView / VerticalPlayer"
    participant VC as "VideoController (Dart)"
    participant VP as "VideoPlayerController (Media3 / AVPlayer)"
    participant API as "api.dramaru.com (Nginx -> Kong -> hls Edge -> Postgres)"
    participant CDN as "video.dramaru.com (Yandex Cloud CDN)"

    UI->>VC: "Swipe settles -> play() / init()"
    VC->>VP: "VideoPlayerController.networkUrl(master.m3u8)"
    VP->>API: "Hop 1: GET /functions/v1/hls/.../master.m3u8 (no-store)"
    API-->>VP: "200 M3U8 (DEFAULT=YES on episode default lang e.g. ru)"
    par "Hop 2: Uncached Sub-Playlists"
        VP->>API: "GET .../video.m3u8 (PostgREST + Postgres RPC)"
        VP->>API: "GET .../audio-ru.m3u8 (PostgREST + Postgres RPC)"
    end
    API-->>VP: "Signed CDN URLs (?md5=...&expires=...)"
    VP->>CDN: "Hop 3: New TLS + HTTP Range init + 6s Seg 0 (video.mp4 + audio-ru.mp4)"
    CDN-->>VP: "Video + RU Audio bytes"
    VP-->>VC: "initialize() resolves"
    opt "Viewer prefers non-default audio e.g. en"
        VC->>VP: "_applyLanguage() -> getAudioTracks() + selectAudioTrack(en)"
        VP->>API: "Hop 4: GET .../audio-en.m3u8"
        VP->>CDN: "HTTP Range init + 6s Seg 0 (audio-en.mp4)"
    end
    VC->>VC: "_didVideoReady = true (CoverImage removed immediately)"
    VC->>VP: "player.play() + unawaited WebVTT http.get()"
```

#### Summary by Playback Surface
1. **Discovery Feed (`FeedView`):**
   - On startup, `FeedService.loadFeed()` calls `get_personal_feed(p_exclude, p_page_size: 10)`. `_replaceVideos()` (`feed.dart:331-344`) constructs `VideoController`s for all 10 items, sets `idx = 0`, and calls `_resumePlayback()` -> `play()` **without** calling `focusOn(0)`.
   - Swiping triggers `itemBuilder` (`feed.dart:445`), which calls `controller!.init()`, then `_pageChange(idx)` pauses previous, sets current, calls `play()`, and finally calls `focusOn(idx)` (which initializes `idx + 1` and releases `|i - idx| > 1`). When `idx > videoCount - 3`, `loadMore()` appends the next 10 items.
2. **Series Episode Player (`DramaPlayerView` -> `VerticalPlayer`):**
   - Loads full series via `get_drama_list(p_drama_id)` (`drama_service.dart`), constructs a `VideoController` for every episode upfront, starts playback on `defaultOrder - 1`, and calls `focusOn(curOrder - 1)` in `initState` (`vertical_player.dart:129`).
   - During swipe drag, `_pageController.addListener()` (`vertical_player.dart:115-123`) calls `setState` as soon as `page.round()` crosses `0.5`, while `itemBuilder` (`vertical_player.dart:235`) forces `videoController.pause()` on non-current widgets wrapped in `KeepAliveWrapper`.
   - At episode end (`onCompleted`), auto-swipes to `i + 1` via `_pageController.nextPage(duration: 300ms, curve: Curves.easeOut)`.
3. **Legacy Progressive MP4 vs Dubbed HLS:**
   - Legacy `episodes.video_path` points directly to a signed Yandex CDN `.mp4` URL (skipping Hops 1–2 and Hop 4 above), requiring only CDN TLS/connection + `moov` Range fetch (`-movflags +faststart`).
   - Dubbed `episode_media` episodes always pay the 3-to-4-hop `hls/index.ts` manifest + Range startup tax.
4. **Web Player (`web/src/assets/js/watch.js`):**
   - Not a vertical feed; episode navigation updates URL/DOM, re-calls `loadEpisodes(drama.id)` (`watch.js:492`), destroys the existing `Hls` instance (`watch.js:325-343`), and instantiates a new `Hls({ enableWorker: false })` on the single `<video>` element (`preload="metadata"`).

### 2.4 Core Feature Audit Findings (Areas A–G)

- **A. Predictive Video Preloading:**
  - **Current support:** Basic `1`-ahead preload via `PlayerController.focusOn(index, keep: 1)` (`player_controller.dart:108-120`), active in `VerticalPlayer` but **missing on initial load in `FeedView`** (`feed.dart:331-344`).
  - **Gaps:** No `index + 2` lookahead, no scroll-direction prediction (`index - 1` preload when scrolling up), no playback-progress trigger (e.g., triggering preload once current clip finishes buffering or reaches `> 30%` watch time), and no adaptive throttling via `connectivity_plus` (`feed.dart:227-253` only toasts offline state — and contains a bug where `_networkInterrupt` is never set `true` on disconnect). Note also that `visibility_detector` in `app/pubspec.yaml` is completely unused.
- **B. Buffering Optimization:**
  - **Current support:** None explicitly configured. Both Media3 ExoPlayer (`video_player_android: 2.12.2`) and `AVPlayer` (`video_player_avfoundation: 2.12.2`) run with plugin default buffering policies (in Media3 `DefaultLoadControl`, default min/max/playback/rebuffer thresholds favor sustained multi-second streaming rather than `< 500 ms` preload-only bursts).
  - **Causes of interruption & latency:** (1) Large `6s` fMP4 HLS segments (`-hls_time 6` in `sync.mjs:307`) require fetching up to 6 seconds of video + audio just to assemble Segment 0 + init box cleanly; (2) Concurrent `focusOn()` preload competes at full buffer budget with current playback on slow links; (3) No Dart control over `preferredForwardBufferDuration` (iOS) or `LoadControl` (Android).
- **C. Hardware Video Decoding:**
  - **Current support:** Supported via Media3 `MediaCodec` (Android) and `AVPlayer` VideoToolbox (iOS) for `H.264` + `AAC`. Android enables `android:hardwareAccelerated="true"` (`AndroidManifest.xml`), does NOT set `FLAG_SECURE` (`MainActivity.kt` uses `CONTENT_SENSITIVITY_SENSITIVE` on API 35+), and leaves `VideoPlayer` on default `TextureView` mode (safer than `SurfaceView` inside scrolling `PageView` clipping/z-ordering). iOS `Info.plist` enables 120Hz UI transitions (`CADisableMinimumFrameDurationOnPhone = true`).
  - **Software-decode / compatibility gap:** `deploy/media-sync/sync.mjs:342` uses FFmpeg `-c copy` for dubbed episode video after checking only `codec === 'h264'`. It does **not** enforce High@L4.0, 8-bit `yuv420p`, or `<= 2s` keyframe spacing (unlike `prepare-videos.sh:125-133`), creating risk of silent software fallback (`OMX.google` / `c2.android.avc.decoder`) or seek/start stalls on non-conformant ingested sources.
- **D. Player Reuse and Lifecycle:**
  - **Current support:** Zero native player reuse; every video creates a new `VideoPlayerController.networkUrl` (`video_controller.dart:225`) and disposes it in `release()` (`video_controller.dart:495-517`).
  - **Resource & leak hazards:**
    1. **Cross-route 6-decoder pileup:** `DramaChannelView` keeps `FeedView` alive (`KeepAliveWrapper`); navigating to `DramaPlayerView` only pauses `FeedView` (`PlaybackScope`), leaving up to 6 active native decoders (`3` + `3`) resident across routes.
    2. **Unawaited async disposal:** `focusOn()` calls `controller.release()` without awaiting `player.dispose()`, letting new `initialize()` calls race ahead of native decoder release during fast swipes.
    3. **Unbounded Flutter widget retention:** `VerticalVideoPage` (`wantKeepAlive => true` at `vertical_video_page.dart:45`) plus `VerticalPlayer`'s `KeepAliveWrapper` (`vertical_player.dart:238`) never allow `PageView` to evict scrolled `VerticalVideoPage` state or decoded cover images.
    4. **Wasted controller handoff:** Tapping "Watch Now" in `FeedView` (`DramaLeading` / `RecommendBar`) opens `DramaPlayerView`, throws away the already-buffered Episode 1 `VideoController`, calls `get_drama_list`, and re-initializes Episode 1 cold.
- **E. Instant Video Transition:**
  - **Gaps preventing `< 200 ms` / `0 ms` black frame:**
    1. Neither `FeedView` (`feed.dart:435`) nor `VerticalPlayer` (`vertical_player.dart:200`) sets `allowImplicitScrolling: true` on `PageView.builder` (`cacheExtent = 0.0`), so the next page's widget and texture are not mounted prior to the drag gesture.
    2. `VideoController._create()` flips `_didVideoReady = true` right after `seekTo` / `_applyLanguage` (`video_controller.dart:243`), dismissing `CoverImage` (`vertical_video_page.dart:85,267`) **before** the native player's first decoded frame is guaranteed drawn on the texture (and while `_player == null` briefly during retries/re-inits, revealing `Colors.black`).
    3. Every position tick triggers `_notify()` -> rebuilding `VerticalVideoPage`, `_PlayView`, `VideoControl`, and speed labels synchronously during gestures/playback.
    4. `VerticalPlayer._pageController.addListener()` triggers extra mid-swipe `setState` rebuilds (`vertical_player.dart:115-123`) while `itemBuilder` executes `videoController.pause()` (`vertical_player.dart:235`).
- **F. Caching Strategy:**
  - **Current state:**
    - **Subtitles:** In-memory FIFO `Map<String, String>` `_vttCache` capped at `40` entries (`video_controller.dart:106,466`).
    - **Images:** Flutter default in-memory `ImageCache` via unconfigured `Image.network` in `CoverImage` (`cover_image.dart:26`); no disk cache, no `cacheWidth` (unlike `home_page.dart:599`), no `precacheImage`.
    - **Video / Audio bytes:** **None.** Zero disk cache (no ExoPlayer `SimpleCache`, no iOS cache/proxy).
  - **Critical cache-key trap:** CDN links (`?md5=...&expires=...`) and HLS links (`?exp=...&sig=...`) rotate every 10 minutes (`ceil(.../600)*600`). Any disk cache keyed by full URL will suffer periodic cache misses across 10-minute boundaries; caches MUST key by canonical immutable resource identity (e.g., `episode_id` + asset type/track).
- **G. Network Optimization:**
  - **Strengths:** `api.dramaru.com` terminates TLS with HTTP/2 (`http2 on;` in `deploy/nginx/templates/dramaru-aliases.conf`) and upstream keepalive to Kong (`proxy_http_version 1.1`, `Connection ""` in `proxy-kong.conf`). Yandex Cloud CDN supports Range requests and edge caching (`max-age=2592000, immutable`).
  - **Bottlenecks:**
    1. `backend/supabase/functions/hls/index.ts:31` sends `Cache-Control: private, no-store`, forcing fresh Deno + PostgREST + Postgres execution for every `master.m3u8`, `video.m3u8`, `audio-*.m3u8`, and `.vtt` fetch even though underlying URLs are valid for ~6 hours (rounded to 10-min buckets).
    2. Native players open separate connections to `api.dramaru.com` and `video.dramaru.com` on cold start; Flutter does not pre-warm DNS/TLS to CDN on app boot.
    3. `VideoController._downloadVtt` (`video_controller.dart:479`) uses top-level `http.get()`, bypassing `TimeoutHttpClient` and preventing persistent HTTP connection reuse across subtitle requests.
    4. `PlayerController.addVideos()` (`player_controller.dart:78-79`) reuses `get_drama_list` for `refreshVideo`, over-fetching an entire series JSON payload just to refresh one Feed item's expired URL.

---

## 3. Feature Feasibility Matrix

| Feature | Supported Now | Required Changes | Difficulty | Priority |
|---|---|---|---|---|
| **Predictive Preloading** | **Partial** (`1`-ahead in `VerticalPlayer`; missing on initial load in `FeedView`; no lookahead/direction/network awareness) | Fix `FeedView` initial `focusOn(0)`; move init out of `itemBuilder`; preload cover images (`precacheImage` + `cacheWidth`); add debounced scheduler reacting to watch progress, swipe direction/velocity, and `connectivity_plus` state (`2`-ahead metadata + manifest/seg0 on Wi-Fi, `1`-ahead metadata-only or head-bytes on cellular). | Low–Medium | **P0 (Critical)** |
| **Adaptive Buffering** | **No** (`video_player: 2.14.1` exposes no buffer duration or `LoadControl` configuration) | Split active vs preload buffering profiles (`minBufferMs` / `bufferForPlaybackMs` vs `maxBufferMs`) via thin native platform channels/forks on `video_player_android` (Media3 `DefaultLoadControl`) and `video_player_avfoundation` (`preferredForwardBufferDuration`), plus repackage HLS fMP4 segments from `6s` to `2s` in `sync.mjs`. | Medium–High | **P1 (High)** |
| **Hardware Decoding** | **Yes (with ingestion gap)** (Media3 `MediaCodec` + iOS `AVPlayer` VideoToolbox enabled for H.264/AAC; `sync.mjs` `-c copy` omits profile/level/GOP validation) | Enforce H.264 High@L4.0 (or Main), 8-bit `yuv420p`, `<= 30fps`, `2s` GOP validation/re-encode fallback in `sync.mjs`; keep `TextureView` on Android inside `PageView` and cap global active decoders `<= 2–3` to prevent `MediaCodec` exhaustion. | Low | **P1 (High)** |
| **Player Reuse** | **No** (new `VideoPlayerController.networkUrl` per item; up to 6 concurrent decoders across Feed + DramaPlayer routes) | Introduce app-wide bounded `PlayerPoolManager` (`max 2–3` decoders across all routes), sequentially await/serialize `dispose()` before allocating new decoders (Tier 1 Dart pool), and evaluate native controller/source reset on Tier 2; reuse Episode 1 controller when jumping from Feed to DramaPlayer. | Medium (Tier 1) / High (Native reset) | **P0 (Critical)** |
| **Instant Transition** | **Partial / Degraded** (`PageView.builder` exists, but lacks `allowImplicitScrolling`, flickers on premature cover removal, rebuilds per tick, leaks `KeepAlive` pages) | Enable `allowImplicitScrolling: true` (pre-mounts next `Texture`); scope progress `ValueNotifier`s away from whole-page `ListenableBuilder`; remove double `KeepAlive` and `itemBuilder` side-effects; keep `CoverImage` visible until `value.position > Duration.zero` / first frame callback; stop `VerticalPlayer` mid-swipe `setState`. | Low–Medium | **P0 (Critical)** |
| **Video Caching** | **No** (only 40-entry RAM `_vttCache`; `NetworkImage` RAM cache only; zero disk media cache) | Implement canonical (`episode_id + asset`, signature-stripped) LRU disk cache: Android Media3 `SimpleCache` (250–500 MB cap) + iOS local HTTP caching proxy / pre-buffered head-segment store (`<= 500 MB`), plus persistent image disk caching (`cacheWidth`-bounded) for covers. | Medium–High | **P1 (High)** |
| **Network Optimization** | **Partial** (HTTP/2 on API, Keepalive to Kong, Yandex CDN Range + immutable S3 objects; broken by `no-store` playlists, 4-hop language switch, `6s` segments, unpooled VTT client) | Pass `?lang=<pref>` from app to `hls/index.ts` so `master.m3u8` marks preferred audio `DEFAULT=YES` (eliminating Hop 4); shorten `Cache-Control` from `no-store` to `private, max-age=300` (inside 10-min sig window) + batch prefetch URLs in feed RPC; reduce HLS segment duration (`6s` -> `2s`); reuse pooled `http.Client` for VTT; optionally add a lower-bitrate 480p rendition later. | Low–Medium | **P0 (Critical)** |

---

## 4. Recommended Architecture

### 4.1 Evaluation of Player Strategies (Option A vs Option B vs Option C)

| Comparison Dimension | Option A: Single Player (Reuse 1 Controller) | Option B: Dual Player (Active + Next Preload) | Option C: Player Pool (Current + Prev + Upcoming `N >= 3`) |
|---|---|---|---|
| **Transition Latency** | **High (`350–1,200+ ms` Est.)** — Swipe cannot start loading next video until swipe finishes, or requires tearing down/swapping source dynamically during gesture. Note: `video_player` 2.14.1 has **no `setMediaSource` swap API**, forcing full `dispose()` + `initialize()` on every swipe. | **Near-Instant (`< 150–250 ms` Est.)** — Next video (`Player B`) initializes & buffers first segment silently while `Player A` plays; swipe swaps playback focus and pre-renders immediately. | **Near-Instant (`< 120–200 ms` Est.)** — Instant forward *and* backward (`Prev` warm) transitions; `Prev` stays decoded when viewer swipes back to re-watch. |
| **RAM Consumption** | **Lowest (~80–130 MB Est. video heap)** — 1 decoded frame buffer + 1 native player. | **Moderate (~160–240 MB Est. video heap)** — 2 native decoders & frame surfaces resident at once. | **Moderate–High (`240–360+ MB` if `N=3`; `450+ MB` if `N>=4` Est.)** — Scales linearly per native player & surface texture. |
| **CPU / GPU Usage** | Low steady-state, but **CPU spike during swipe** (blocking frame budget with init/teardown). | Balanced — Background demux/init runs while `Player A` decodes smoothly. **Zero double-playback** if `Player B` stays paused after 1st frame/head-buffer. | Higher background CPU/GPU memory pressure if `N >= 3` surfaces remain active simultaneously. |
| **Implementation Complexity (on Flutter `video_player`)** | **High** if trying to swap source cleanly without `video_player` API changes; **Low** (bad UX) if recreating on swipe. | **Low–Medium** — Maps cleanly onto two dedicated player slots managed in Dart; compatible with existing `video_player` now and native extensions later. | **Medium** (global bounded pool of size `N=2–3`) to **High** (if `N > 3` needs complex eviction). |
| **Device Compatibility** | **Highest** — Never stresses low-end Android `MediaCodec` limits (commonly 3–4 concurrent HW H.264 instances on budget chipsets). | **High** — `2` concurrent decoders fit safely inside nearly all Android SoC & iOS `AVPlayer` limits (provided `FeedView` & `DramaPlayerView` share the budget!). | **Conditional** — Safe at `N=3` on mid/high-end devices; **risks `MediaCodec` failure** on budget Android devices or if routes aren't globally coordinated. |
| **Stability** | High decoder stability, poor UX jitter on fast swipes. | **High** — Deterministic 2-slot state machine (`active`, `standby`), minimal race surface if async `dispose()` is serialized. | **Good** if `N <= 3` and slots await disposal cleanly; fragile if unbounded (`keep >= 2` uncoordinated). |
| **Scalability (Long Sessions)** | Constant RAM, repetitive network cost on swipe-back. | Constant RAM across 100+ swipes once `KeepAlive` leak is removed and paired with a **disk cache** for swipe-back. | Constant RAM across 100+ swipes if pool strictly caps active decoders (`max 2–3`) and evicts widget `KeepAlive`s cleanly. |

### 4.2 Recommended Approach for DramaRU

**Recommended Strategy:** **App-Wide Adaptive Bounded Player Pool (`N = 2` Dual-Player default on constrained/cellular devices; `N = 3` `[prev, curr, next]` Sliding Pool on Wi-Fi / higher-RAM devices)** paired with a **Shared Canonical LRU Disk Cache** and **Fast-Start Single-Hop HLS**.

Why this hybrid of **Option B (Dual Player)** and **Bounded Option C (`N = 3`)** fits DramaRU best:
1. **Fixes the Real-World Hardware Ceiling Immediately:** Today's codebase effectively tries to run `N = 3` *per route* (`keep = 1` -> `prev`, `curr`, `next`) **twice** (`FeedView` kept alive behind `DramaPlayerView` = **6 decoders**). Unifying both routes under a single app-wide `PlayerPoolManager` capped at `2` slots (minimum viable smooth forward swipe, Option B semantics) or `3` slots (adding warm backward swipe on capable devices) guarantees DramaRU stays safely under Android budget `MediaCodec` limits while cutting peak decoder RAM by **50–67%**.
2. **Staged Without Rewriting the Entire Playback Stack:** Unlike switching to `media_kit` (which bundles `libmpv`/FFmpeg binaries, adds ~15–25 MB APK/IPA size, risks subtle hardware-decode regressions on diverse Russian Android devices, and breaks existing `video_player` integration), keeping `video_player_android` (Media3 ExoPlayer) and `video_player_avfoundation` (`AVPlayer`) lets DramaRU execute **Tier 1** purely in Dart + Backend/HLS (`focusOn` fixes, UI isolation, `?lang=` manifest, `2s` segments, global pool budget) and **Tier 2** via targeted native extensions (ExoPlayer `SimpleCache` + `DefaultLoadControl`, iOS `preferredForwardBufferDuration` + local cache proxy).
3. **Eliminates Re-Download Penalty Without Keeping 5 Decoders:** Keeping the *previous* video warm does not require holding a 3rd heavy `MediaCodec` decoder on low-end phones when a **2-slot Dual Player + Disk Cache** can re-open `index - 1` from local SSD/flash in `< 100 ms` with zero CDN bandwidth.

### 4.3 Target Architecture Diagram

```mermaid
flowchart TD
    UI["UI Layer: FeedView & VerticalPlayer (PageView + allowImplicitScrolling)"]
    Cov["Cover Layer: Disk-Cached CoverImage (cacheWidth + precacheImage)"]
    Scheduler["PreloadScheduler (Progress > 25%, Swipe Direction, Connectivity, AppLifecycle)"]
    Pool["App-Wide PlayerPoolManager (Global Decoder Cap: N=2 Cellular/Low-RAM, N=3 Wi-Fi)"]
    HandOff["Route Controller Handoff (Feed Ep 1 -> DramaPlayer Reuse)"]

    SlotA["Active Player Slot (Current Video: Full Buffer, Audio Focus, Wakelock)"]
    SlotB["Next Preload Slot (index + 1: Head Buffer Only, First Frame Ready, Muted)"]
    SlotC["Optional Warm Prev Slot (index - 1 on N=3 Devices Only)"]

    Buf["Native Buffer Profile (Media3 DefaultLoadControl / AVPlayer preferredForwardBufferDuration)"]
    Disk["Canonical Disk Cache (Key: episode_id + asset + lang, Signature-Stripped LRU 250-500 MB)"]
    Net["Backend & CDN (api.dramaru.com ?lang= Fast HLS / video.dramaru.com HTTP Range 2s Seg)"]

    UI --> Cov
    UI --> Scheduler
    UI --> HandOff
    HandOff --> Pool
    Scheduler --> Pool
    Pool --> SlotA
    Pool --> SlotB
    Pool --> SlotC
    SlotA --> Buf
    SlotB --> Buf
    SlotC --> Buf
    Buf --> Disk
    Disk --> Net
    Cov --> Net
```

### 4.4 End-to-End Data Flow
1. **Cold Feed / Series Load:**
   - App queries `get_personal_feed` or `get_drama_list` (both returning `cover_url` + signed `play_url` / HLS `master.m3u8?lang=<userLang>&...`).
   - Before mounting page `1`, UI calls `precacheImage` for covers `0, 1, 2` (using bounded `cacheWidth`), while `PlayerPoolManager` allocates `Slot A` for index `0` and **immediately** enqueues `Slot B` (index `1`) once index `0` reaches first frame (`Slot B` stays paused & muted).
2. **Preload Scheduling (`PreloadScheduler`):**
   - While `Slot A` plays index `i`, only minimal progress `ValueNotifier` updates drive the scrubber; `VerticalVideoPage` does **not** rebuild the video tree.
   - Once index `i` buffers past startup (`bufferForPlaybackMs`) or playback crosses ~20–30%, `Slot B` prepares `i + 1` (`2s` Segment 0 + init box on Wi-Fi; metadata + init/`512 KB` head on cellular) and warms `_vttCache` via a shared persistent `http.Client`.
   - If the user reverses scroll direction, `PreloadScheduler` flips priority to `i - 1`.
3. **Concurrent Transition on Swipe (`i` -> `i + 1`):**
   - Because `allowImplicitScrolling: true` is set, page `i + 1`'s `Texture` and pre-warmed `CoverImage` are already laid out before the finger finishes dragging.
   - On page snap (`_pageChange`), `Slot A` pauses immediately; `Slot B` promotes to `Active` and calls `play()`, **keeping `CoverImage` visible until first decoded video frame/position progression (`position > Duration.zero` / native rendered-frame callback)** -> eliminating black flashes.
4. **Slot Recycling & Decoder Protection:**
   - Old `Slot A` (`i - 1`) either enters `Slot C` (if `N = 3`) or is released sequentially (`await slot.dispose()` queued behind a mutex) before `Slot B` begins initializing `i + 2`.
   - Any intermediate page skipped during a rapid fling (`> 1` page/sec) is debounced (~120–180 ms) so `itemBuilder` never spawns wasted native decoders.
5. **Feed -> DramaPlayer Route Transition:**
   - Tapping "Watch Series" transfers ownership of the playing Episode 1 `VideoController` slot directly into `DramaPlayerView` (or explicitly releases `FeedView` decoder slots prior to activating `DramaPlayerView`), enforcing the single global `N = 2–3` ceiling.
6. **Cache Hit Across Rotating Signed URLs:**
   - Media requests pass through Media3 `SimpleCache` (Android) / local HTTP caching proxy (iOS) with a custom `CacheKeyFactory` stripping `md5`, `expires`, `exp`, and `sig` query parameters so previously downloaded segments hit local storage seamlessly across 10-minute signature windows.

---

## 5. Performance Analysis

> **Methodology Warning:** Because mobile builds and hardware profiling could not be run on this host, **Measured** metrics reflect verified static code/configuration values, whereas **Estimated** runtime timings are engineering projections derived from the codebase's exact network hops, segment sizes, and player lifecycle.

### 5.1 Measured Metrics (Static Codebase & Infrastructure Facts)

| Parameter | Measured / Verified Value | Source Citation |
|---|---|---|
| Feed RPC page size | `10` items/request; prefetch at `idx > count - 3`; exclusion cap `500` IDs | `app/lib/src/solutions/minidrama/constants/common.dart:14`, `feed.dart:483`, `feed_service.dart:68` |
| Active player window size | `keep = 1` per route (max `3` per route, **`6` across `FeedView` + `DramaPlayerView`**) | `player_controller.dart:108`, `drama_channel.dart:197-203` |
| Dubbed HLS segment length | **`6` seconds** (`-hls_time 6`, fMP4 `single_file+independent_segments`) | `deploy/media-sync/sync.mjs:307-311` |
| Legacy MP4 encoding profile | `720x1280`, H.264 High@L4.0, max `2500 kbps` (`bufsize 5000k`), `2s` forced keyframes, `+faststart` | `backend/scripts/prepare-videos.sh:125-133` |
| Video ABR renditions | **`1` rendition only** (no bitrate ladder in MP4 or HLS `master.m3u8`) | `backend/supabase/migrations/20261202000100_multilang_hls.sql:171-177` |
| HLS playlist HTTP cache header | `Cache-Control: private, no-store` (every playlist/VTT hits Postgres) | `backend/supabase/functions/hls/index.ts:31` |
| Signed URL expiry & bucket | `21600s` (6h) TTL quantized to `600s` (`10m`) steps; client renews `5m` before expiry | `20261024000100_cdn_signed_urls.sql:90`, `20261202000100_multilang_hls.sql:108`, `video_controller.dart:92` |
| Media S3 & CDN cache header | `Cache-Control: public, max-age=2592000, immutable` (30 days); query-ignored cache key | `deploy/media-sync/sync.mjs:301`, `docs/video-pipeline.md:127-129` |
| Serial network hops (Dubbed HLS) | **3 hops** (default lang) / **4 hops** (non-default lang after post-init switch) | `video_controller.dart:225-242,414-441`, `20261202000100_multilang_hls.sql` |
| Subtitle VTT memory cache | Max `40` entries FIFO in RAM; zero disk cache; unpooled `http.get()` per fetch | `video_controller.dart:106,466,479` |
| Video disk cache | **`0 MB` (none)** | `app/pubspec.yaml`, `video_controller.dart` |
| `PageView.builder` `allowImplicitScrolling` | `false` (default omitted) -> pre-swipe widget cacheExtent = `0` | `feed.dart:435-449`, `vertical_player.dart:200-247` |
| Android HW accel / iOS display | `hardwareAccelerated="true"`, min iOS `15.0`, ProMotion `120Hz` enabled (`true`) | `AndroidManifest.xml`, `project.pbxproj`, `Info.plist` |

### 5.2 Estimated Metrics (Current Baseline vs Target Post-Optimization)

| Metric | Audit Target | Current Baseline `[Estimated]` | Achievable After Phase 1–2 `[Estimated]` | Achievable After Phase 3 (Full Plan) `[Estimated]` | Feasibility Notes |
|---|---|---|---|---|---|
| **Swipe-to-first-frame** | **< 200 ms** | `150–400 ms` if preloaded; **`600–1,800 ms` cold** (Feed item 2 bug, rapid swipe, or non-default lang HLS 4-hop waterfall) | **`100–250 ms`** (warm next slot + `allowImplicitScrolling` + `?lang=` server default) | **`< 80–180 ms`** (`2s` HLS segments + `SimpleCache` / local cache + 2–3 slot global pool) | Achievable for forward swipes; fast skips (`> 3` pages/sec) fall back briefly to precached cover + fast CDN fetch. |
| **Next video readiness** | **Before swipe** | **Partial** (`0%` on Feed initial index `0->1`; partial thereafter for default lang; broken on fast swipe/lang switch) | **`~80–90%` forward swipes** when watch duration `>= 2s` | **`> 95%` normal-pace swipes** (Wi-Fi) / **`~85%`** (4G) | Depends on watch dwell time vs RTT; `< 1s` rapid flings cannot finish full prebuffer before release. |
| **Black frame during transition** | **0 ms target** | **Intermittent `50–400+ ms` black flash** (`CoverImage` hidden before 1st decoded frame + empty `Container(Colors.black)` + no `allowImplicitScrolling`) | **`0 ms` on ready slots** (keep `CoverImage` until frame progression + pre-mounted page) | **`0 ms` consistent** (instant first-frame swap + disk-cached covers) | **Target achievable.** |
| **Unnecessary player initialization** | **Minimize** | **High** (up to `6` across routes; `itemBuilder` inits flings past skipped pages; zero controller reuse) | **Reduced ~50–70%** (global `N=2–3` cap + swipe debounce + Feed->Drama handoff) | **Near-optimal** (no cross-route waste; zero re-init on back-swipe within cache/slot window) | Limited by `video_player` lacking URL-swap unless native pool extension is added in Tier 2. |
| **Dropped frames** | **< 1% target** | **Elevated during swipe/tick `[Estimated 2–8%]`** (per-tick full `VerticalVideoPage` rebuilds + `VerticalPlayer` listener `setState` + sync `dispose()`/`init()`) | **`< 1–2%`** (scoped scrubber `ValueNotifier`s + debounced init + no `itemBuilder` side effects) | **`< 1%`** (`SurfaceTexture` warm + async serialized release) | Achievable on mid/high Android & iOS; budget Android chipsets require strict `N=2` decoder cap. |
| **Memory usage** | **Stable during long scrolling** | **Unbounded growth `[Estimated +150 to +500 MB over 50+ swipes]`** (widget `KeepAlive` never evicts + un-downsampled `CoverImage` + up to 6 decoders) | **Flat plateau `[Estimated ~180–280 MB]`** (`N=2–3` global decoders + `KeepAlive` evicted outside `+/-1` + `cacheWidth`) | **Flat bounded plateau `[Estimated ~160–240 MB]`** + bounded disk LRU (`250–500 MB`) | Removing `wantKeepAlive => true` on `VerticalVideoPage` is critical for stability. |
| **Network usage** | **Adaptive to connection** | **Fixed / Wasteful** (`6s` HLS preload regardless of 4G/cellular; RU audio discarded on EN switch; no disk cache on replay) | **Moderately reduced (`-20–35%` duplicate audio/manifest bytes)** via `?lang=` + debounced preload | **Adaptive** (`connectivity_plus` Wi-Fi vs cellular preload budget + local disk cache hits + `2s` segments) | Without multi-bitrate ABR ladder, cellular adapts *preload depth*, not video bitrate, unless a 480p variant is added later. |
| **Playback interruption** | **Minimize** | **Moderate rebuffer risk** on weak networks (2.5 Mbps single-bitrate, 6s HLS segment alignment, VTT unpooled TCP, un-throttled background preload competing with active playback) | **Reduced** (`2s` GOP/segments + no competing `itemBuilder` storm + priority pause during active stall) | **Low** (active-prioritized native `LoadControl` + adaptive preload suspension when `slotA.buffered < 3s`) | Full adaptive quality under `< 1.5 Mbps` 3G still requires an optional 480p ABR rendition. |

### 5.3 Unknown Metrics (Require On-Device Instrumentation)
The following metrics **cannot be determined statically** and remain **Unknown** until profiled on real hardware:
- Exact P50 / P95 / P99 time-to-first-frame (`TTFF`) on Russian production CDN edge nodes (`video.dramaru.com` & `api.dramaru.com`) across Moscow/regional ISPs and mobile carriers.
- Exact Postgres execution latency of `public.hls_playlist()`, `public.get_personal_feed()`, and `public.get_drama_list()` under concurrent mobile traffic.
- Per-device hardware `MediaCodec` H.264 simultaneous instance ceilings on target low-end/mid-range Android devices (e.g., MediaTek Helio / Snapdragon 6xx devices) under `N=2` vs `N=3` concurrent players.
- Actual memory footprint per active `VideoPlayerController` (`Texture` + Media3/AVPlayer native buffer + Flutter `ImageCache`) and thermal/battery mAh/hour delta across a 60-minute binge session.
- Actual CDN byte-hit ratio and egress savings from switching `-hls_time 6` -> `-hls_time 2` combined with client-side disk caching.

### 5.4 Local Execution Availability & Proposed 9-Point Test Plan

**Why Local Execution Was Unavailable:**  
Inspection of the Windows execution environment confirmed `flutter` (`NOT_FOUND`) and `dart` (`NOT_FOUND`) are absent, with no iOS Xcode toolchain (requires macOS per `AGENTS.md`) and no attached Android/iOS emulator or physical device. Consistent with the audit directive ("do not modify source code", "do not install dependencies"), no toolchains were installed and no mobile runtime tests were run.

**Proposed Verification Test Plan (Run on Real Devices Before & After Each Phase):**

| # | Test Scenario | Procedure & Tooling | Acceptance Criteria |
|---|---|---|---|
| **1** | **Cold Video Startup Latency** | Log monotonic timestamps (`Stopwatch`) from `VideoController.play()` / `init()` -> `player.initialize()` -> first `value.position > Duration.zero` (`app/` profile build `--profile`) on both Legacy MP4 and Dubbed HLS (`ru` and non-default `en`). | Legacy MP4 & Cached HLS TTFF `<= 300 ms` cold; Dubbed HLS `en` equal to `ru` (zero 4th-hop regression). |
| **2** | **Swipe-to-First-Frame Latency** | Measure delta from `PageController` page-settle / `onPageChanged` to first non-black rendered video frame using high-speed video/screen capture (`adb shell screenrecord` / iOS QuickTime 60–120fps frame count) + Flutter DevTools frame timeline. | `< 200 ms` P90 on Wi-Fi and LTE when dwell time on previous video `>= 2s`. |
| **3** | **Consecutive Video Transitions** | Automated driver script (`integration_test` / `adb shell input swipe`) executing 30 consecutive forward swipes (2s dwell each) and 10 backward swipes across both `FeedView` and `VerticalPlayer`. | Zero stuck spinners, zero audio overlap between adjacent videos, `< 1%` janked Flutter UI frames (`> 16.6 ms` / `> 8.3 ms` ProMotion). |
| **4** | **Slow Network Conditions** | Throttle device via Android Emulator / Charles Proxy / iOS Network Link Conditioner to **3G / Slow LTE (`1.5 Mbps`, `180 ms` RTT)**. | Active playback takes priority over preload; preload cancels or suspends when active buffer `< 3s`; zero permanent deadlock. |
| **5** | **Unstable Network & Offline Recovery** | Toggle Airplane Mode / drop packets mid-playback & mid-swipe, then restore after 5s and 20s; verify `_networkInterrupt` recovery and `retry()` path. | Playback auto-recovers smoothly without losing feed position or leaking hung native sockets. |
| **6** | **Long Scrolling Session (Memory Leak Check)** | Scroll through **150+ videos** continuously in `FeedView`, plus 20 round-trips `FeedView` <-> `DramaPlayerView` (`Watch Series`). Capture `adb shell dumpsys meminfo com.dramaru.app` and DevTools Memory heap snapshots every 25 videos. | Native + Dart heap + Graphics (`EGL mtrack`) plateau after ~10 videos (`< 10%` drift between video #20 and #150). |
| **7** | **RAM, CPU, GPU & Battery Profiling** | Run 30-minute continuous watch session under Android Studio Profiler / `dumpsys batterystats` / Xcode Instruments (`Core Animation`, `Time Profiler`, `Energy Log`). | Sustained `60/120 fps` UI during swipes; zero thermal throttling alarms; battery drain within baseline +/- 5% despite preloading. |
| **8** | **Player Leaks & Decoder Exhaustion** | Inspect `adb shell dumpsys media.codec` and `dumpsys media.player` on budget Android (`3–4 GB` RAM) during rapid random swipes and route transitions (`Feed` -> `DramaPlayer` -> `Home` -> `Feed`). | Total active `MediaCodec` H.264 decoder instances never exceed configured pool cap (`2` or `3`); `0` `CodecException` / `NO_MEMORY` crashes. |
| **9** | **Multi-Device & Aspect Ratio Matrix** | Test portrait (9:16), landscape (`orientation == 1`), dubbed (`en`/`ru` + WebVTT), `18+` age-gated, and `IOS_READER_MODE=true` across: Low-end Android (API 26–29, 3 GB RAM), Mid/High Android (API 33–35), older iPhone (iOS 15, 60Hz), and ProMotion iPhone (iOS 17+, 120Hz). | Zero layout clipping, exact cover -> frame handoff on both portrait & landscape aspect ratios, compliance checks intact. |

---

## 6. Implementation Roadmap

### Phase 1: Quick Wins (Zero Native Changes, Immediate Latency & Stability Fixes)
- **Files / Components to Modify:**
  - `app/lib/src/solutions/minidrama/pages/feed.dart`
  - `app/lib/src/solutions/minidrama/widgets/drama_player/vertical_player.dart`
  - `app/lib/src/solutions/minidrama/widgets/vertical_page/vertical_video_page.dart`
  - `app/lib/src/solutions/minidrama/video_sdk/video_controller.dart`
  - `app/lib/src/widgets/cover_image.dart`
  - `app/lib/src/solutions/minidrama/widgets/drama_player/resolution_setting.dart` (cleanup)
  - `app/pubspec.yaml` (remove unused `visibility_detector` in cleanup pass if verified unused across tests)
- **Required Changes:**
  1. Fix `FeedView._replaceVideos()` (`feed.dart:331-344`) to call `_playerController.focusOn(0)` immediately so video `#2` preloads on first frame.
  2. Remove synchronous `controller!.init()` from `PageView.builder`'s `itemBuilder` (`feed.dart:445`) and remove `videoController.pause()` from `VerticalPlayer.itemBuilder` (`vertical_player.dart:235`).
  3. Add `allowImplicitScrolling: true` to `PageView.builder` in both `feed.dart` and `vertical_player.dart` so Flutter pre-mounts adjacent pages' textures and covers before swipe ends.
  4. Remove `AutomaticKeepAliveClientMixin` (`wantKeepAlive => true`) from `VerticalVideoPage` and redundant `KeepAliveWrapper` in `VerticalPlayer`; keep page recycling automatic while metadata stays lightweight in `PlayerController`.
  5. Stop per-tick full-page rebuilds: separate high-frequency progress/buffer `ValueNotifier<Duration>` from coarse playback/readiness `ChangeNotifier` states in `VideoController` so only `VideoControl` scrubber & subtitles rebuild on position ticks (`VerticalVideoPage` stays static).
  6. Stop calling `setState` mid-swipe inside `_pageController.addListener()` (`vertical_player.dart:115-123`); rely cleanly on `onPageChanged` (or `ValueNotifier<int>` for footer episode number).
  7. Delay hiding `CoverImage` until native `value.isInitialized && (position > Duration.zero || isBuffering == false && didFirstFrame)` rather than flipping `_didVideoReady` before playback surface draws; give `CoverImage` a `cacheWidth` (e.g., `720`) and call `precacheImage` for `idx + 1, idx + 2`.
  8. Reuse a single persistent `http.Client` (matching `TimeoutHttpClient`) for `_downloadVtt` (`video_controller.dart:479`), and fix the `_networkInterrupt = true` connectivity bug (`feed.dart:233`).
- **Dependencies:** None (uses existing Flutter & Dart packages).
- **Estimated Complexity:** **Low** (2–4 engineering days).
- **Potential Risks:** Removing `KeepAlive` resets transient local UI state (`_isLikeLocally` in `vertical_video_page.dart:47`) when pages scroll off-screen unless moved into `VideoController`/model state; changing `_didVideoReady` condition must handle paused-at-0ms / seek-to-resume states so the poster does not stay stuck over paused video.

### Phase 2: Playback Architecture Improvements (Global Decoder Budget & HLS Hop Reduction)
- **Files / Components to Modify:**
  - `app/lib/src/solutions/minidrama/video_sdk/player_controller.dart`
  - `app/lib/src/solutions/minidrama/video_sdk/video_controller.dart`
  - `app/lib/src/solutions/minidrama/pages/drama_channel.dart`
  - `app/lib/src/solutions/minidrama/pages/drama_player.dart`
  - `app/lib/src/solutions/minidrama/widgets/vertical_page/drama_leading.dart` & `recommend_bar.dart`
  - `app/lib/src/service/playback_scope.dart`
  - `backend/supabase/functions/hls/index.ts` & `backend/supabase/migrations/20261202000100_multilang_hls.sql` (new migration) & `deploy/media-sync/sync.mjs`
- **Required Changes:**
  1. Replace per-screen uncoordinated `focusOn` windows with an **app-wide `PlayerPoolManager`** (`maxSlots = 2` on constrained devices, `maxSlots = 3` otherwise). Pushing `/drama_player` **must release** inactive `FeedView` decoder slots (and reuse Episode 1's already-initialized `VideoController` when jumping from `FeedView` to `DramaPlayerView`).
  2. Serialize native `player.dispose()` calls (queue/await disposal completion before calling `VideoPlayerController.initialize()` on a new slot) and debounce rapid swipes (`~120–180 ms` settle threshold before preloading neighbors).
  3. **HLS Fast-Start Backend Upgrade:** Accept optional signed/validated `lang` query param in `master.m3u8` / `_hls_url` (or client passes preferred `?lang=en|ru`) so `hls_playlist()` sets `DEFAULT=YES,AUTOSELECT=YES` on the user's preferred audio track in `master.m3u8` — **eliminating Hop 4 post-init track switching**.
  4. Replace `Cache-Control: private, no-store` in `backend/supabase/functions/hls/index.ts` with `Cache-Control: private, max-age=300` (safe inside the 10-minute signature bucket) for repeat visits, and warm DNS/TLS to CDN domain at app boot.
  5. Replace `FeedView`'s `refreshVideo` call to `GET_DRAMA_LIST` (`player_controller.dart:78`) with a lightweight single-episode link-refresh RPC (`refresh_episode_play_url`) so feed URL renewal does not pull every episode of a drama.
  6. Update `deploy/media-sync/sync.mjs` to package dubbed HLS at **`-hls_time 2`** (2-second fMP4 segments matching `prepare-videos.sh` 2s GOP) and validate H.264 profile/level/`yuv420p`/keyframe cadence before `-c copy`.
- **Dependencies:** Backward-compatible DB migration + Edge Function deploy (`hls/index.ts`); optional background re-packaging of existing `episode_media` assets from `6s` to `2s` segments.
- **Estimated Complexity:** **Medium** (1–2 weeks).
- **Potential Risks:** Modifying `_hls_url` query strings must keep HMAC canonical signature intact (`hls:<episode>:<expires>` remains valid while `lang` hint only reorders `DEFAULT=YES`); re-segmenting existing S3 `episode_media` files temporarily increases origin storage/CDN cache churn during rollout.

### Phase 3: Advanced Preloading, Buffer Tuning, and Video Disk Caching
- **Files / Components to Modify:**
  - `app/lib/src/solutions/minidrama/video_sdk/` (new `PreloadScheduler` & cache key normalizer)
  - `app/android/` & iOS native bridge (`app/ios/Runner/`) or thin maintained fork/wrapper over `video_player_android` (`2.12.2`) & `video_player_avfoundation` (`2.12.2`)
  - Optional: backend ABR evaluation (`480p` + `720p` in `sync.mjs` and `hls_playlist()`)
- **Required Changes:**
  1. **Native Buffer & Disk Cache on Android (Media3):** Inject custom `DefaultLoadControl` (faster initial playback start e.g. `bufferForPlaybackMs = 500–800 ms`, smaller preload ceiling on standby slots e.g. `maxBufferMs = 4000–6000 ms`) and singleton `SimpleCache` (`LeastRecentlyUsedCacheEvictor`, `250–500 MB` limit) with a custom `CacheKeyFactory` stripping dynamic `?md5=&expires=&exp=&sig=` signature params so entries key by `<episode_id>/<asset>`.
  2. **Native Buffer & Disk Cache on iOS (`AVPlayer`):** Configure `AVPlayerItem.preferredForwardBufferDuration` (`~3–4s` on standby preload, dynamic on active) and add an in-app loopback caching HTTP proxy (`127.0.0.1:<port>`, `CacheKey = episode_id + path`) or segment head-prefetcher (`<= 500 MB` LRU) compliant with **152-FZ** (100% local on-device).
  3. **Bandwidth-Aware `PreloadScheduler`:** Use `connectivity_plus` + `activePlayer.buffered` telemetry to adjust preload depth (`2` next items on Wi-Fi/5G; `1` next head-segment on 4G; pause preloading completely whenever active slot buffer drops `< 3s` or app goes background).
  4. **(Optional Adaptive Bitrate):** Add a `480p` (`~900–1200 kbps`) H.264 variant alongside `720p` in `deploy/media-sync/sync.mjs` and `hls_playlist()` if telemetry shows `< 2 Mbps` cellular buffering stalls in regional Russia.
- **Dependencies:** Native Kotlin (Media3 `androidx.media3:media3-datasource`) and Swift (`AVFoundation` / `URLSession` local cache or GCD/Network listener); careful testing with Screen Protection & Audio Capture policies.
- **Estimated Complexity:** **Medium–High** (2–3 weeks).
- **Potential Risks:** Modifying or pinning forked `video_player_android` / `video_player_avfoundation` adds Flutter upgrade maintenance overhead; iOS `AVURLAsset` custom schemes (`AVAssetResourceLoaderDelegate`) have known quirks with HLS AES/Byte-Range (`#EXT-X-BYTERANGE`), making a tiny local `127.0.0.1` loopback HTTP proxy safer than `AVAssetResourceLoaderDelegate` for fMP4 HLS.

### Phase 4: Performance Tuning and Stress Testing
- **Files / Components to Modify:**
  - `app/integration_test/` (test suite covering the 9-point plan)
  - Optional telemetry/logging instrumentation in `app/lib/src/solutions/minidrama/video_sdk/`
- **Required Changes:**
  1. Execute the full 9-point device test matrix (Section 5.4) across low-end Android, high-end Android, iOS 15, and 120Hz ProMotion iPhone.
  2. Tune LRU disk cache budget (`250 MB` vs `500 MB`), rapid-swipe debounce window (`100 ms` vs `200 ms`), preload trigger threshold (`20%` vs `40%` playback), and Android `N=2` vs `N=3` RAM cutoffs based on real telemetry.
  3. Validate 436-FZ age-gate guarantees (ensure `18+` episodes are never prefetched or written into disk cache for unverified accounts/iPhone) and verify zero foreign host network calls (152-FZ).
  4. Add optional non-blocking web episode preloading (`<link rel="prefetch">` / background `hls.js` episode cache without re-calling `loadEpisodes` on every click in `web/src/assets/js/watch.js`) if desktop/mobile-web smoothness is also desired.
- **Dependencies:** Physical test devices, macOS + Xcode (for iOS), Android Studio / ADB, Supabase staging environment.
- **Estimated Complexity:** **Medium** (1 week).
- **Potential Risks:** Hardware-specific `MediaCodec` bugs on budget chipsets only surface under stress testing; tuning overly aggressive prefetching can inflate Yandex Cloud CDN egress costs without improving completion rate.

---

## 7. Risk Assessment & Mitigation

| Risk | Why It Matters in DramaRU's Codebase | Mitigation Strategy |
|---|---|---|
| **1. Excessive RAM usage** | `VerticalVideoPage` (`wantKeepAlive => true`) + `VerticalPlayer`'s `KeepAliveWrapper` never evict scrolled pages, while `KeepAlive` on `FeedView` leaves up to 6 native players + full-res `CoverImage`s in RAM. | Remove `wantKeepAlive` from `VerticalVideoPage`, enforce global cap of `2–3` native players via `PlayerPoolManager`, set `cacheWidth` on `CoverImage`, and clear ImageCache / standby slots on `didHaveMemoryPressure()`. |
| **2. Hardware decoder limitations** | Budget Android SoCs typically allow only `3–4` concurrent HW H.264 `MediaCodec` decoders. Current `FeedView` + `DramaPlayerView` can allocate `6`, and `sync.mjs` `-c copy` doesn't validate H.264 profile/level. | Enforce single app-wide decoder pool (`N=2` on `< 4 GB` RAM / low-end Android, `N=3` max elsewhere), serialize `await dispose()` before new `init()`, and validate H.264 High@L4.0 `yuv420p` in `sync.mjs`. |
| **3. Network bandwidth consumption** | Preloading multiple `6s` fMP4 segments or switching from default `ru` to `en` after init downloads wasted bytes on cellular connections. | Shorten HLS segments to `2s`, pass `?lang=` in `master.m3u8` so wrong audio is never downloaded, pause preloading when `ConnectivityResult.mobile` & active buffer `< 3s`, and preload only init + 1 segment (`2s`) ahead. |
| **4. Concurrent player conflicts** | Pushing `DramaPlayerView` from `FeedView` (`PlaybackScope.onHidden`) only pauses `FeedView` players; unawaited `release()` overlaps audio focus / `AudioTrack` / surface teardown with new `play()`. | Gate all playback behind `PlayerPoolManager`: enforce single active audio owner, verify `!_allowed || !_wantPlay` + mute before teardown, and cleanly hand off or release `FeedView` decoders on route push. |
| **5. Race conditions during rapid swiping** | Calling `init()` inside `itemBuilder` (`feed.dart:445`) plus unawaited `release()` in `focusOn` causes thundering-herd network/decoder churn and stale async completions (`_playRevision`, `_langRevision`). | Stop calling `init()` in `itemBuilder`; drive preload purely from debounced `_pageChange` (`~150 ms` settle); keep monotonic revision tokens (`_playRevision`, `_releases`, `_langRevision`) and cancel stale in-flight fetches. |
| **6. Cache invalidation** | Storing entire CDN URLs as cache keys fails every 10 minutes (`ceil(.../600)*600`); editing/re-encoding an episode on S3 (`episode_media.updated_at` / `episodes.video_path`) could serve stale cached bytes. | Key disk cache cleanly by `<episode_id>:<media_version_or_etag>:<asset_file>` stripping `md5`/`expires`/`exp`/`sig`; tie version token to `episodes`/`episode_media` `updated_at` (or S3 path hash) + enforce `250–500 MB` LRU eviction. |
| **7. Video source expiration** | Signed CDN & HLS URLs expire (`21600s` default); backgrounded app sessions hit expired tokens (`_expiryMargin = 5m`) and trigger slow full `get_drama_list` retries in `FeedView`. | Keep `_sourceExpired` check (`video_controller.dart:122`), add dedicated fast single-episode `refresh_episode_play_url` RPC for Feed, and re-sign playlists before preloading if remaining TTL `< 15 min`. |
| **8. Background playback** | Holding decoders/buffering when backgrounded or covered by screen-capture lock (`ScreenProtectionService`) wastes battery, bandwidth, and triggers iOS/Android background resource kills. | Hook `AppLifecycleState.paused/inactive` and `PlaybackScope.onHidden` to cancel all pending preloads immediately and release standby slots (retaining active state metadata + `_resumeAt`). |
| **9. Battery consumption** | Maintaining `3+` active native decoders, waking radio repeatedly for `no-store` playlist RPCs, and full-tree `ListenableBuilder` rebuilds every 200ms drain battery and cause GPU/CPU heat. | Use `N=2` Dual-Player + disk cache where appropriate, isolate scrubber `ValueNotifier` updates from full page trees, batch playlist/URL metadata, and leverage hardware decode strictly (`H.264` 8-bit). |
| **10. CDN costs (Yandex Cloud CDN)** | `6s` uncached preloads on unused items (`idx + 1`, `idx + 2`) + post-init audio track switches + swipe-back re-downloads multiply Yandex Cloud CDN egress bytes. | Implement local disk LRU cache (eliminates repeat/back-swipe egress), fix non-default language pre-selection (`?lang=`), preload only `2s` Seg 0 ahead on swipe settle, and avoid preloading `> 1` video ahead on cellular. |

---

## 8. Final Verdict

### Verdict: **Feasible with architectural changes**

**Codebase-Backed Justification:**  
Achieving TikTok-grade smooth vertical transitions (**`< 200 ms` swipe-to-first-frame, `0 ms` black frames, stable long-session RAM**) is **realistic and well within reach** on DramaRU's existing Flutter (`video_player` / Media3 / `AVPlayer`) + Supabase + Yandex Cloud CDN architecture, **without** rewriting the app in native Android/iOS or introducing heavy third-party C++/FFmpeg engines (`media_kit`), and **without** violating 152-FZ (Russian hosting), 436-FZ (`age_rating`), or App Store Reader rules (`IOS_READER_MODE=true`).

However, the goal **cannot** be achieved through trivial parameter tweaks alone because five structural bottlenecks confirmed in the source code actively fight smooth playback today:
1. **Six-decoder cross-route leak & missing initial Feed preload** (`feed.dart:331-344`, `drama_channel.dart:197-203`, `player_controller.dart:108-120`).
2. **Unbounded Flutter widget `KeepAlive` + per-tick full-tree rebuilds + missing `allowImplicitScrolling`** (`vertical_video_page.dart:45,109`, `vertical_player.dart:115,200,238`).
3. **Premature `CoverImage` removal before first rendered frame** (`video_controller.dart:243`, `vertical_video_page.dart:267`).
4. **3-to-4-hop uncached HLS startup (`no-store`) with `6s` segments and post-init language switching** (`hls/index.ts:31`, `deploy/media-sync/sync.mjs:307`, `video_controller.dart:241,414-441`).
5. **Lack of buffer control and canonical disk caching** (`video_player: 2.14.1` defaults with zero disk cache across rotating 10-minute signed URLs).

**Most Efficient Path Forward:**  
Execute **Phase 1 (Quick Wins)** and **Phase 2 (App-Wide Dual/3-Slot PlayerPoolManager + Single-Hop `?lang=` `2s`-Segment HLS)** first—these resolve the most severe latency, flicker, cross-route decoder exhaustion, and RAM growth bugs using the existing stack—followed by **Phase 3 (Native Media3 `SimpleCache` / iOS Local Caching Proxy + Buffer Tuning)** and **Phase 4 (9-Point On-Device Stress Verification)** once mobile test devices and toolchains are attached.
