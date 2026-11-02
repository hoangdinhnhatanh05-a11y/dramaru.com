import 'package:phim_ngan_ai/src/service/age_gate_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';

Future<List<DramaMeta>> loadRelatedDramas(String dramaId) async {
  final includeAdult = await ageGate.includeAdult();
  final result = await Request.rpc('get_related_dramas_for_me', {
    'p_drama_id': dramaId,
    'p_limit': 6,
    'p_include_adult': includeAdult,
  });
  return (result as List)
      .map((item) => DramaMeta.fromJson(item as Map<String, dynamic>))
      .toList();
}
