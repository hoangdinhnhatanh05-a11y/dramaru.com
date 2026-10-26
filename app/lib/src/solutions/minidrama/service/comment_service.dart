import 'package:phim_ngan_ai/src/solutions/minidrama/meta/comment_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/api.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/common.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';

class Comments {
  List<Comment> comments = [];
  late final String vid;
  get commentCount => comments.length;
  Comments({
    required this.vid,
  });

  add(Comment comment) {
    comments.add(comment);
  }

  Future<RequestStatus> loadComments() async {
    final res = await Request.rpc(GET_VIDEO_COMMENT, {'p_episode_id': vid});
    if (res is List) {
      final data = res;

      for (var item in data) {
        comments.add(Comment.fromJson(item));
      }
    }
    return RequestStatus.SUCCESS;
  }

  Future<void> post(String content) async {
    await Request.rpc(ADD_COMMENT, {'p_episode_id': vid, 'p_content': content});
  }
}
