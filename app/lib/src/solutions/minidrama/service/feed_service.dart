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

  Future<RequestStatus> loadFeed({int minItems = DEFAULT_FEED_PAGE_SIZE}) async {
    final generation = _generation;
    final initialCount = _feedList.length;
    try {
      // The server returns one priority group at a time. A short page can
      // contain just one unseen title while other eligible titles remain.
      // Fill a swipeable page before waiting for the user to reach its end.
      while (_feedList.length - initialCount < minItems) {
        final res = await Request.rpc('get_personal_feed', {
          'p_exclude': List<String>.of(_exclude),
          'p_page_size':
              DEFAULT_FEED_PAGE_SIZE - (_feedList.length - initialCount),
        }).timeout(const Duration(seconds: 10));
        if (generation != _generation) return RequestStatus.FAILED;
        if (res is! List) throw StateError('Invalid feed response');
        final before = _feedList.length;
        if (res.isNotEmpty) {
          for (var item in res) {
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
        // An exhausted catalog may cycle already excluded titles. Stop on
        // no new titles, not on a short page, and never append duplicates.
        _hasMore = _feedList.length > before;
        if (!_hasMore) break;
      }
      return RequestStatus.SUCCESS;
    } catch (e) {
      _logger.e('fetch feed fail', error: e);
      // Keep a successfully fetched short page usable if the next call fails.
      // hasMore stays true so reaching its end can retry the remaining titles.
      return generation == _generation && _feedList.length > initialCount
          ? RequestStatus.SUCCESS
          : RequestStatus.FAILED;
    }
  }
}
