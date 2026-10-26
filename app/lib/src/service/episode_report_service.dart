import 'dart:io';
import 'package:supabase_flutter/supabase_flutter.dart';

class EpisodeReportService {
  Future<void> submit({
    required String episodeId,
    required String kind,
    required String description,
    required int positionSeconds,
  }) async {
    final platform =
        Platform.isIOS ? 'ios' : (Platform.isAndroid ? 'android' : 'other');
    await Supabase.instance.client.rpc('submit_episode_report', params: {
      'p_episode_id': episodeId,
      'p_kind': kind,
      'p_description': description.trim(),
      'p_position_seconds': positionSeconds.clamp(0, 86400),
      'p_platform': platform,
    }).timeout(const Duration(seconds: 20));
  }
}

final episodeReports = EpisodeReportService();
