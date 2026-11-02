import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_item_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/common.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'package:logger/logger.dart';

Logger _logger = Logger();

class FeedService {
  final List<String> _exclude = [];
  int _generation = 0;
  bool _hasMore = true;

  bool get hasMore => _hasMore;

  int get feedCount => _feedList.length;

  final List<DramaItem> _feedList = [];

  List<DramaItem> getFeedList() {
    return _feedList;
  }

  void addFeed(DramaItem feed) {
    _feedList.add(feed);
  }

  void removeFeed(int index) {
    if (index >= 0 && index < _feedList.length) {
      _feedList.removeAt(index);
    }
  }

  void dispose() {
    _generation++;
    _exclude.clear();
    _hasMore = true;
    _feedList.clear();
  }

  Future<RequestStatus> loadFeed() async {
    final generation = _generation;
    try {
      final res = await Request.rpc('get_personal_feed', {
        'p_exclude': List<String>.of(_exclude),
        'p_page_size': DEFAULT_FEED_PAGE_SIZE,
      });
      if (generation != _generation) return RequestStatus.FAILED;
      if (res is List) {
        final data = res;
        final before = _feedList.length;
        if (data.isNotEmpty) {
          for (var item in data) {
            final drama = DramaItem.fromJson(item);
            if (_feedList.any((item) =>
                item.dramaMeta?.dramaId == drama.dramaMeta?.dramaId)) {
              continue;
            }
            _feedList.add(drama);
            final id = drama.dramaMeta?.dramaId;
            if (id != null) {
              _exclude.remove(id);
              _exclude.add(id);
              if (_exclude.length > 500) _exclude.removeAt(0);
            }
          }
        }
        _hasMore = _feedList.length > before;
        return RequestStatus.SUCCESS;
      }
      return RequestStatus.FAILED;
    } catch (e) {
      _logger.e('fetch feed fail', error: e);
      return RequestStatus.FAILED;
    }
  }
}
