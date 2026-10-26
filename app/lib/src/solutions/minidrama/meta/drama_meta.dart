import 'package:collection/collection.dart';

class DramaMeta {
  String? dramaId; 
  String? dramaTitle; 
  int? dramaPlayTimes; 
  String? dramaCoverUrl;
  bool? newRelease; 
  int? dramaLength; 
  int? dramaVideoOrientation; 
  String? dramaDescription;
  int? freeEpisodes;
  int? episodePrice;
  List<String> tags;
  // dramas with several seasons: every season is a drama of its own, the
  // seasons of one franchise share seasonGroup (get_drama_seasons); both
  // null for a single-season drama
  String? seasonGroup;
  int? seasonNumber;
  // age mark of 436-ФЗ: 0, 6, 12, 16 or 18; null from an older server
  int? ageRating;

  DramaMeta({
    this.dramaId,
    this.dramaTitle,
    this.dramaPlayTimes,
    this.dramaCoverUrl,
    this.newRelease,
    this.dramaLength,
    this.dramaVideoOrientation,
    this.dramaDescription,
    this.freeEpisodes,
    this.episodePrice,
    this.tags = const [],
    this.seasonGroup,
    this.seasonNumber,
    this.ageRating,
  });

  // "Сезон N" is shown from the second season on
  bool get isLaterSeason => (seasonNumber ?? 0) > 1;

  // 18+ dramas ask the viewer to confirm their age before playing
  bool get isAdult => (ageRating ?? 0) >= 18;


  factory DramaMeta.fromJson(Map<String, dynamic> json) => DramaMeta(
        dramaId: json['drama_id'] as String?,
        dramaTitle: json['drama_title'] as String?,
        dramaPlayTimes: json['drama_play_times'] as int?,
        dramaCoverUrl: json['drama_cover_url'] as String?,
        newRelease: json['new_release'] as bool?,
        dramaLength: json['drama_length'] as int?,
        dramaVideoOrientation: json['drama_video_orientation'] as int?,
        dramaDescription: json['drama_description'] as String?,
        freeEpisodes: json['free_episodes'] as int?,
        episodePrice: json['episode_price'] as int?,
        tags: (json['tags'] as List?)?.cast<String>() ?? const [],
        seasonGroup: json['season_group'] as String?,
        seasonNumber: json['season_number'] as int?,
        ageRating: json['age_rating'] as int?,
      );

  Map<String, dynamic> toJson() => {
        'drama_id': dramaId,
        'drama_title': dramaTitle,
        'drama_play_times': dramaPlayTimes,
        'drama_cover_url': dramaCoverUrl,
        'new_release': newRelease,
        'drama_length': dramaLength,
        'drama_video_orientation': dramaVideoOrientation,
        'drama_description': dramaDescription,
        'free_episodes': freeEpisodes,
        'episode_price': episodePrice,
        'tags': tags,
        'season_group': seasonGroup,
        'season_number': seasonNumber,
        'age_rating': ageRating,
      };

  @override
  bool operator ==(Object other) {
    if (identical(other, this)) return true;
    if (other is! DramaMeta) return false;
    final mapEquals = const DeepCollectionEquality().equals;
    return mapEquals(other.toJson(), toJson());
  }

  @override
  int get hashCode =>
      dramaId.hashCode ^
      dramaTitle.hashCode ^
      dramaPlayTimes.hashCode ^
      dramaCoverUrl.hashCode ^
      newRelease.hashCode ^
      dramaLength.hashCode ^
      dramaVideoOrientation.hashCode;
}
