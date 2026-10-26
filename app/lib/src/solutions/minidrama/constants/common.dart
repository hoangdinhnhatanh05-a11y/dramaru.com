// ignore_for_file: constant_identifier_names, non_constant_identifier_names
import 'package:phim_ngan_ai/src/localization/l10n.dart';

// length of the username
const USERNAME_LENGTH = 6;

// Request status enum
enum RequestStatus {
  SUCCESS,
  FAILED,
}

// feed page size
const DEFAULT_FEED_PAGE_SIZE = 10;

enum LoadStatus {
  LOADING,
  SUCCESS,
  FAILED,
  NET_FAIL,
}

// 播放速度
enum PlaySpeed {
  EXTREMELY_FAST(3.0),
  VERY_FAST(2.0),
  FAST(1.5),
  NORMAL(1.0),
  SLOW(0.5);

  final double speed;
  const PlaySpeed(this.speed);
}

// displayName: the quality as shown in the player; AUTO is translated
enum VideoResolution {
  AUTO('Auto'),
  TTVideoEngineResolutionTypeSD('360P'),
  TTVideoEngineResolutionTypeHD(
    '480P',
  ),
  TTVideoEngineResolutionTypeHD_H('540P'),
  TTVideoEngineResolutionTypeFullHD('720P'),
  TTVideoEngineResolutionType1080P('1080P'),
  TTVideoEngineResolutionType2K('2K'),
  TTVideoEngineResolutionType4K('4K');

  final String displayName;
  const VideoResolution(this.displayName);

  String label(AppLocalizations l10n) =>
      this == AUTO ? l10n.videoQualityAuto : displayName;
}
