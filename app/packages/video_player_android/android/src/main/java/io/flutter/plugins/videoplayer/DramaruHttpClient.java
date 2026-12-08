package io.flutter.plugins.videoplayer;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.okhttp.OkHttpDataSource;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import okhttp3.ConnectionPool;
import okhttp3.OkHttpClient;

@OptIn(markerClass = UnstableApi.class)
final class DramaruHttpClient {
  private static final int MAX_IDLE_CONNECTIONS = 8;
  private static final long KEEP_ALIVE_DURATION_MINUTES = 5L;
  private static final long CONNECT_TIMEOUT_SECONDS = 6L;
  private static final long READ_TIMEOUT_SECONDS = 8L;

  private DramaruHttpClient() {}

  private static final class Holder {
    static final OkHttpClient INSTANCE =
        new OkHttpClient.Builder()
            .connectionPool(
                new ConnectionPool(
                    MAX_IDLE_CONNECTIONS, KEEP_ALIVE_DURATION_MINUTES, TimeUnit.MINUTES))
            .connectTimeout(CONNECT_TIMEOUT_SECONDS, TimeUnit.SECONDS)
            .readTimeout(READ_TIMEOUT_SECONDS, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .build();
  }

  @NonNull
  static OkHttpClient get() {
    return Holder.INSTANCE;
  }

  @NonNull
  static DataSource.Factory createDataSourceFactory(
      @NonNull Map<String, String> httpHeaders, @Nullable String userAgent) {
    OkHttpDataSource.Factory factory = new OkHttpDataSource.Factory(get());
    if (userAgent != null) {
      factory.setUserAgent(userAgent);
    }
    if (!httpHeaders.isEmpty()) {
      factory.setDefaultRequestProperties(httpHeaders);
    }
    return factory;
  }
}
