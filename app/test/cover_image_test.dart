import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'package:phim_ngan_ai/src/widgets/cover_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final url in [null, '']) {
    testWidgets('a missing cover ($url) shows a placeholder, not an error',
        (tester) async {
      await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: CoverImage(url, width: 64))));
      expect(find.byKey(const Key('cover-placeholder')), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a cover link becomes a network image', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: CoverImage('https://images.example.test/a.jpg'))));
    expect(find.byType(Image), findsOneWidget);
    // the test environment refuses network images: the error builder runs
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cover-placeholder')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('an episode without a size plays as portrait 9:16', () {
    final video = VideoController(
        videoMeta: VideoMeta.fromJson({'vid': 'e1', 'order': 1}),
        dramaMeta: DramaMeta.fromJson({'drama_id': 'd1'}));
    expect(video.isVertical, isTrue);
    expect(video.aspectRatio, closeTo(9 / 16, 1e-9));
  });
}
