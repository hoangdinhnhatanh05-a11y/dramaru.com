import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/widgets/drama_grid.dart';

class DramaFinishedPanel extends StatefulWidget {
  const DramaFinishedPanel({
    super.key,
    required this.drama,
    required this.loadRecommendations,
    required this.onSelected,
    required this.onReplay,
    required this.onClose,
  });

  final DramaMeta drama;
  final Future<List<DramaMeta>> Function() loadRecommendations;
  final ValueChanged<DramaMeta> onSelected;
  final VoidCallback onReplay;
  final VoidCallback onClose;

  @override
  State<DramaFinishedPanel> createState() => _DramaFinishedPanelState();
}

class _DramaFinishedPanelState extends State<DramaFinishedPanel> {
  late Future<List<DramaMeta>> _recommendations;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _recommendations = Future.sync(widget.loadRecommendations)
        .timeout(const Duration(seconds: 12));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return BlockSemantics(
        child: Material(
      key: const Key('drama-finished'),
      color: const Color(0xFF101014),
      child: SafeArea(
        child: Column(children: [
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              key: const Key('finished-close'),
              tooltip: l10n.close,
              onPressed: widget.onClose,
              icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.check_circle_outline_rounded,
                        color: Color(0xFFEE3B74), size: 48),
                    const SizedBox(height: 16),
                    Semantics(
                      liveRegion: true,
                      header: true,
                      child: Text(l10n.dramaFinished,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                              color: Colors.white)),
                    ),
                    const SizedBox(height: 8),
                    Text(widget.drama.dramaTitle ?? '',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 16, color: Colors.white70)),
                    const SizedBox(height: 20),
                    OutlinedButton.icon(
                      key: const Key('finished-replay'),
                      onPressed: widget.onReplay,
                      icon: const Icon(Icons.replay),
                      label: Text(l10n.dramaReplay),
                    ),
                    const SizedBox(height: 24),
                    FutureBuilder<List<DramaMeta>>(
                      future: _recommendations,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const Center(
                              child: CircularProgressIndicator());
                        }
                        if (snapshot.hasError) {
                          return Column(children: [
                            Text(l10n.relatedDramasFailed,
                                textAlign: TextAlign.center),
                            TextButton(
                              key: const Key('finished-retry'),
                              onPressed: () => setState(_load),
                              child: Text(l10n.retry),
                            ),
                          ]);
                        }
                        final dramas = snapshot.data ?? const [];
                        if (dramas.isEmpty) {
                          return Text(l10n.relatedDramasEmpty,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white70));
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(l10n.relatedDramas,
                                style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white)),
                            const SizedBox(height: 16),
                            // Rows size to their contents, including larger text.
                            for (var i = 0; i < dramas.length; i += 2)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 20),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: _tile(context, dramas[i])),
                                    const SizedBox(width: 16),
                                    Expanded(
                                        child: i + 1 < dramas.length
                                            ? _tile(context, dramas[i + 1])
                                            : const SizedBox.shrink()),
                                  ],
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ]),
            ),
          ),
        ]),
      ),
    ));
  }

  Widget _tile(BuildContext context, DramaMeta drama) => Semantics(
        button: true,
        child: DramaCoverTile(
          key: Key('related-drama-${drama.dramaId}'),
          dramaMeta: drama,
          caption: context.l10n.episodesCount(drama.dramaLength ?? 0),
          onTap: () => widget.onSelected(drama),
        ),
      );
}
