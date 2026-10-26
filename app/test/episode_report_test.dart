import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/episode_report_service.dart';
import 'package:phim_ngan_ai/src/widgets/episode_report.dart';
import 'package:phim_ngan_ai/src/theme.dart';

class _FakeReports extends EpisodeReportService {
  final calls = <Map<String, dynamic>>[];
  Object? failure;
  Completer<void>? pending;

  @override
  Future<void> submit(
      {required String episodeId,
      required String kind,
      required String description,
      required int positionSeconds}) async {
    calls.add({
      'episode': episodeId,
      'kind': kind,
      'description': description,
      'position': positionSeconds
    });
    if (failure case final error?) {
      failure = null;
      throw error;
    }
    await pending?.future;
  }
}

void main() {
  final l10n = lookupAppLocalizations(appLocale);
  late _FakeReports service;
  setUp(() => service = _FakeReports());

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: appTheme,
      home: Scaffold(
          body: EpisodeReportForm(
        episodeId: 'episode-3',
        dramaTitle: 'Сериал',
        episodeNumber: 3,
        positionSeconds: 75,
        service: service,
      )),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> send(WidgetTester tester) async {
    final button = find.byKey(const Key('episode-report-send'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets('report captures the episode and position and confirms delivery',
      (tester) async {
    await open(tester);
    await tester.enterText(
        find.byKey(const Key('episode-report-details')), 'Зависает видео');
    await send(tester);
    expect(service.calls.single, {
      'episode': 'episode-3',
      'kind': 'playback',
      'description': 'Зависает видео',
      'position': 75
    });
    expect(find.byKey(const Key('episode-report-success')), findsOneWidget);
    expect(find.byKey(const Key('episode-report-send')), findsNothing);
  });

  testWidgets('other reason requires details before sending', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('episode-report-kind')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.reportOther).last);
    await tester.pumpAndSettle();
    await send(tester);
    expect(service.calls, isEmpty);
    expect(find.text(l10n.reportOtherRequired), findsOneWidget);
  });

  testWidgets('failed submission preserves details for a retry',
      (tester) async {
    service.failure = TimeoutException('offline');
    await open(tester);
    await tester.enterText(find.byKey(const Key('episode-report-details')),
        'Нет звука после 1:15');
    await send(tester);
    expect(find.text(l10n.reportFailed), findsOneWidget);
    await send(tester);
    expect(service.calls.length, 2);
    expect(service.calls[0], service.calls[1]);
    expect(find.byKey(const Key('episode-report-success')), findsOneWidget);
  });

  testWidgets('send is disabled while a report is in flight', (tester) async {
    service.pending = Completer<void>();
    await open(tester);
    await send(tester);
    expect(service.calls.length, 1);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('episode-report-send')))
            .onPressed,
        isNull);
    service.pending!.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('episode-report-success')), findsOneWidget);
  });

  testWidgets('rate limits are explained without losing the form',
      (tester) async {
    service.failure = const PostgrestException(message: 'TOO_MANY_REPORTS');
    await open(tester);
    await send(tester);
    expect(find.text(l10n.reportRateLimited), findsOneWidget);
    expect(find.byKey(const Key('episode-report-send')), findsOneWidget);
  });
}
