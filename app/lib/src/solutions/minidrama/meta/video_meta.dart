import 'package:collection/collection.dart';

/// One language of a dubbed episode: an audio track (audio_tracks) or a WebVTT subtitle
/// file (subtitles, with a signed [url]).
class MediaTrack {
  // our language code: 'ru', 'en', ..., 'original' (the voice of the source video)
  final String lang;
  // LANGUAGE of the track in the HLS master playlist, as the player reports it ('zh')
  final String hlsLang;
  final String name;
  final bool isDefault;
  final String? url;

  const MediaTrack(
      {required this.lang,
      required this.name,
      String? hlsLang,
      this.isDefault = false,
      this.url})
      : hlsLang = hlsLang ?? lang;

  static List<MediaTrack> listFromJson(Object? json) {
    if (json is! List) return const [];
    return [
      for (final item in json)
        if (item is Map && item['lang'] is String)
          MediaTrack(
            lang: item['lang'] as String,
            hlsLang: item['hls_lang'] as String?,
            name: (item['name'] as String?) ?? item['lang'] as String,
            isDefault: item['default'] == true,
            url: item['url'] as String?,
          ),
    ];
  }

  Map<String, dynamic> toJson() => {
        'lang': lang,
        if (hlsLang != lang) 'hls_lang': hlsLang,
        'name': name,
        if (isDefault) 'default': true,
        if (url != null) 'url': url,
      };
}

class VideoMeta {
  String? vid;
  int? order;
  bool? vip;
  String? caption;
  double? duration;
  String? coverUrl;
  int? playTimes;
  int? height;
  int? width;
  int? like;
  String? playAuthToken;
  String? subtitleAuthToken;
  String? videoModel;
  int? uid;
  int? displayType;
  String? name;
  String? subtitle;
  // playback link, only once the episode is unlocked
  String? playUrl;
  // price to unlock the episode (coins)
  int? price;
  // languages with their own audio track in the HLS master playlist (play_url)
  List<MediaTrack> audioTracks;
  // WebVTT subtitles per language, only once the episode is unlocked
  List<MediaTrack> subtitles;

  VideoMeta(
      {this.vid,
      this.order,
      this.vip,
      this.caption,
      this.duration,
      this.coverUrl,
      this.playTimes,
      this.height,
      this.width,
      this.like,
      this.playAuthToken,
      this.subtitleAuthToken,
      this.videoModel,
      this.uid,
      this.displayType,
      this.name,
      this.subtitle,
      this.playUrl,
      this.price,
      this.audioTracks = const [],
      this.subtitles = const []});

  factory VideoMeta.fromJson(Map<String, dynamic> json) => VideoMeta(
        vid: json['vid'] as String?,
        order: json['order'] as int?,
        vip: json['vip'] as bool?,
        caption: json['caption'] as String?,
        duration: (json['duration'] as num?)?.toDouble(),
        coverUrl: json['cover_url'] as String?,
        playTimes: json['play_times'] as int?,
        height: json['height'] as int?,
        width: json['width'] as int?,
        like: json['like'] as int?,
        playAuthToken: json['play_auth_token'] as String?,
        subtitleAuthToken: json['subtitle_auth_token'] as String?,
        videoModel: json['video_model'] as String?,
        uid: json['uid'] as int?,
        displayType: json['display_type'] as int?,
        name: json['name'] as String?,
        subtitle: json['subtitle'] as String?,
        playUrl: json['play_url'] as String?,
        price: json['price'] as int?,
        audioTracks: MediaTrack.listFromJson(json['audio_tracks']),
        subtitles: MediaTrack.listFromJson(json['subtitles']),
      );

  Map<String, dynamic> toJson() => {
        'vid': vid,
        'order': order,
        'vip': vip,
        'caption': caption,
        'duration': duration,
        'cover_url': coverUrl,
        'play_times': playTimes,
        'height': height,
        'width': width,
        'like': like,
        'play_auth_token': playAuthToken,
        'subtitle_auth_token': subtitleAuthToken,
        'video_model': videoModel,
        'uid': uid,
        'display_type': displayType,
        'name': name,
        'subtitle': subtitle,
        'play_url': playUrl,
        'price': price,
        'audio_tracks': [for (final t in audioTracks) t.toJson()],
        'subtitles': [for (final t in subtitles) t.toJson()],
      };

  @override
  bool operator ==(Object other) {
    if (identical(other, this)) return true;
    if (other is! VideoMeta) return false;
    final mapEquals = const DeepCollectionEquality().equals;
    return mapEquals(other.toJson(), toJson());
  }

  @override
  int get hashCode =>
      vid.hashCode ^
      order.hashCode ^
      vip.hashCode ^
      caption.hashCode ^
      duration.hashCode ^
      coverUrl.hashCode ^
      playTimes.hashCode ^
      height.hashCode ^
      width.hashCode ^
      like.hashCode ^
      playAuthToken.hashCode ^
      subtitleAuthToken.hashCode ^
      videoModel.hashCode ^
      uid.hashCode ^
      displayType.hashCode ^
      name.hashCode ^
      playUrl.hashCode;
}
