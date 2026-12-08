package io.flutter.plugins.videoplayer;

import android.content.Context;
import android.net.Uri;
import android.util.Log;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.database.StandaloneDatabaseProvider;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.TransferListener;
import androidx.media3.datasource.cache.CacheDataSource;
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor;
import androidx.media3.datasource.cache.SimpleCache;
import java.io.File;
import java.io.IOException;
import java.util.Collections;
import java.util.List;
import java.util.Map;

@OptIn(markerClass = UnstableApi.class)
final class DramaruMediaCache {
  private static final String TAG = "DramaruMediaCache";
  private static final long MAX_BYTES = 256L << 20;

  @Nullable private static SimpleCache instance;
  private static boolean failed;

  private DramaruMediaCache() {}

  @Nullable
  static synchronized SimpleCache get(@NonNull Context context) {
    if (instance != null) {
      return instance;
    }
    if (failed) {
      return null;
    }
    Context app = context.getApplicationContext();
    File dir = new File(app.getCacheDir(), "dramaru_video");
    try {
      instance =
          new SimpleCache(
              dir,
              new LeastRecentlyUsedCacheEvictor(MAX_BYTES),
              new StandaloneDatabaseProvider(app));
      Log.i(TAG, "ready: " + dir.getAbsolutePath() + " max 256 MB");
      return instance;
    } catch (RuntimeException e) {
      failed = true;
      Log.w(TAG, "init failed; disk cache disabled", e);
      return null;
    }
  }

  @NonNull
  static DataSource.Factory wrap(
      @NonNull Context context, @NonNull DataSource.Factory upstream) {
    SimpleCache cache = get(context);
    if (cache == null) {
      return upstream;
    }
    CacheDataSource.Factory cached =
        new CacheDataSource.Factory()
            .setCache(cache)
            .setUpstreamDataSourceFactory(upstream)
            .setCacheKeyFactory(
                spec ->
                    spec.key != null
                        ? spec.key
                        : DramaruCachePolicy.cacheKey(spec.uri.toString()))
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
            .setEventListener(
                new CacheDataSource.EventListener() {
                  @Override
                  public void onCachedBytesRead(long cacheSizeBytes, long cachedBytesRead) {
                    Log.d(
                        TAG,
                        "hit "
                            + cachedBytesRead
                            + " B (cache "
                            + (cacheSizeBytes >> 10)
                            + " KB)");
                  }

                  @Override
                  public void onCacheIgnored(int reason) {
                    Log.d(TAG, "ignored: " + reason);
                  }
                });
    return () -> new Routing(cached.createDataSource(), upstream.createDataSource());
  }

  private static final class Routing implements DataSource {
    private final DataSource cached;
    private final DataSource direct;
    @Nullable private DataSource current;

    Routing(@NonNull DataSource cached, @NonNull DataSource direct) {
      this.cached = cached;
      this.direct = direct;
    }

    @Override
    public void addTransferListener(@NonNull TransferListener transferListener) {
      cached.addTransferListener(transferListener);
      direct.addTransferListener(transferListener);
    }

    @Override
    public long open(@NonNull DataSpec dataSpec) throws IOException {
      DataSource target =
          DramaruCachePolicy.shouldCache(dataSpec.uri.toString()) ? cached : direct;
      current = target;
      return target.open(dataSpec);
    }

    @Override
    public int read(@NonNull byte[] buffer, int offset, int length) throws IOException {
      DataSource active = current;
      if (active == null) {
        throw new IllegalStateException("DataSource is not open");
      }
      return active.read(buffer, offset, length);
    }

    @Nullable
    @Override
    public Uri getUri() {
      DataSource active = current;
      return active == null ? null : active.getUri();
    }

    @NonNull
    @Override
    public Map<String, List<String>> getResponseHeaders() {
      DataSource active = current;
      return active == null ? Collections.emptyMap() : active.getResponseHeaders();
    }

    @Override
    public void close() throws IOException {
      DataSource active = current;
      current = null;
      if (active != null) {
        active.close();
      }
    }
  }
}
