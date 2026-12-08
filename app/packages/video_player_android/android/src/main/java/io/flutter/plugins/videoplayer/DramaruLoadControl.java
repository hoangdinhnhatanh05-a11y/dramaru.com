package io.flutter.plugins.videoplayer;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.Timeline;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.exoplayer.DefaultLoadControl;
import androidx.media3.exoplayer.LoadControl;
import androidx.media3.exoplayer.analytics.PlayerId;
import androidx.media3.exoplayer.source.MediaSource;
import androidx.media3.exoplayer.source.TrackGroupArray;
import androidx.media3.exoplayer.trackselection.ExoTrackSelection;
import androidx.media3.exoplayer.upstream.Allocator;

@OptIn(markerClass = UnstableApi.class)
public final class DramaruLoadControl implements LoadControl {
  private static final int MIN_BUFFER_MS = 15_000;
  private static final int MAX_BUFFER_MS = 30_000;
  private static final int BUFFER_FOR_PLAYBACK_MS = 500;
  private static final int BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS = 1_500;
  private static final long STANDBY_MAX_BUFFER_US = 6_000_000L;

  private final DefaultLoadControl delegate;

  private DramaruLoadControl(@NonNull DefaultLoadControl delegate) {
    this.delegate = delegate;
  }

  @NonNull
  public static LoadControl create(@Nullable Long backBufferDurationMs) {
    DefaultLoadControl.Builder builder =
        new DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                MIN_BUFFER_MS,
                MAX_BUFFER_MS,
                BUFFER_FOR_PLAYBACK_MS,
                BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS);
    if (backBufferDurationMs != null && backBufferDurationMs > 0) {
      int backBufferInt = (int) Math.min(backBufferDurationMs, Integer.MAX_VALUE);
      builder.setBackBuffer(backBufferInt, /* retainBackBufferFromKeyframe= */ true);
    }
    return new DramaruLoadControl(builder.build());
  }

  @Override
  public void onPrepared(@NonNull PlayerId playerId) {
    delegate.onPrepared(playerId);
  }

  @Override
  public void onTracksSelected(
      @NonNull Parameters parameters,
      @NonNull TrackGroupArray trackGroups,
      @NonNull ExoTrackSelection[] trackSelections) {
    delegate.onTracksSelected(parameters, trackGroups, trackSelections);
  }

  @Override
  public void onStopped(@NonNull PlayerId playerId) {
    delegate.onStopped(playerId);
  }

  @Override
  public void onReleased(@NonNull PlayerId playerId) {
    delegate.onReleased(playerId);
  }

  @NonNull
  @Override
  public Allocator getAllocator(@NonNull PlayerId playerId) {
    return delegate.getAllocator(playerId);
  }

  @Override
  public long getBackBufferDurationUs(@NonNull PlayerId playerId) {
    return delegate.getBackBufferDurationUs(playerId);
  }

  @Override
  public boolean retainBackBufferFromKeyframe(@NonNull PlayerId playerId) {
    return delegate.retainBackBufferFromKeyframe(playerId);
  }

  @Override
  public boolean shouldContinueLoading(@NonNull Parameters parameters) {
    if (!parameters.playWhenReady && parameters.bufferedDurationUs >= STANDBY_MAX_BUFFER_US) {
      return false;
    }
    return delegate.shouldContinueLoading(parameters);
  }

  @Override
  public boolean shouldStartPlayback(@NonNull Parameters parameters) {
    return delegate.shouldStartPlayback(parameters);
  }

  @Override
  public boolean shouldContinuePreloading(
      @NonNull PlayerId playerId,
      @NonNull Timeline timeline,
      @NonNull MediaSource.MediaPeriodId mediaPeriodId,
      long bufferedDurationUs) {
    return delegate.shouldContinuePreloading(playerId, timeline, mediaPeriodId, bufferedDurationUs);
  }
}
