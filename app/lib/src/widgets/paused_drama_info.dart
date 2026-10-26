import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/age_gate_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/api.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'package:phim_ngan_ai/src/theme.dart';
import 'package:phim_ngan_ai/src/widgets/age_badge.dart';
import 'package:phim_ngan_ai/src/widgets/favorite_button.dart';

// Shown at the bottom of the player while an episode is paused: the title,
// «Серия N из M · genres», the start of the synopsis and «Подробнее», which
// opens the drama details (poster, full information, «Похожие сериалы»).
class PausedDramaInfo extends StatelessWidget {
  const PausedDramaInfo(
      {super.key,
      required this.dramaMeta,
      required this.episode,
      this.onResume});

  final DramaMeta dramaMeta;
  final int episode;
  // «Смотреть» in the details: plays the paused episode again
  final VoidCallback? onResume;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final meta = dramaMeta;
    final description = (meta.dramaDescription ?? '').trim();
    // taps on the panel stay here instead of resuming the video below
    return GestureDetector(
      key: const Key('paused-info'),
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 40, 16, 16),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Color(0xE6000000), Color(0xF2000000)],
            stops: [0, 0.3, 1],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: Text(meta.dramaTitle ?? '',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Colors.white)),
              ),
              const SizedBox(width: 8),
              AgeBadge(dramaMeta: meta, fontSize: 12),
            ]),
            const SizedBox(height: 6),
            Text(
              [
                (meta.dramaLength ?? 0) > 0
                    ? l10n.episodeOfTotal(episode, meta.dramaLength!)
                    : l10n.episodeNumber(episode),
                ...meta.tags.take(3),
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: Colors.white70),
            ),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 14, height: 1.4, color: Colors.white),
              ),
            ],
            const SizedBox(height: 4),
            TextButton(
              key: const Key('paused-info-details'),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: kAccent,
              ),
              onPressed: () => showDramaDetails(context, meta, onResume),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(l10n.dramaDetails,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w700)),
                const Icon(Icons.chevron_right, size: 20),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

// The details of a drama over the paused player: poster, title, age mark,
// episodes, views, genres, «Мой список», the full synopsis, then
// «Похожие сериалы». «Смотреть» closes it and plays again.
Future<void> showDramaDetails(
    BuildContext context, DramaMeta dramaMeta, VoidCallback? onResume) async {
  final watch = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: kBackground,
    showDragHandle: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.88,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, controller) =>
          _DramaDetails(dramaMeta: dramaMeta, controller: controller),
    ),
  );
  if (watch == true) {
    onResume?.call();
  }
}

// related dramas per drama id, so opening the details again does not ask
// the server again
final _relatedCache = <String, List<DramaMeta>>{};

class _DramaDetails extends StatefulWidget {
  const _DramaDetails({required this.dramaMeta, required this.controller});

  final DramaMeta dramaMeta;
  final ScrollController controller;

  @override
  State<_DramaDetails> createState() => _DramaDetailsState();
}

class _DramaDetailsState extends State<_DramaDetails> {
  List<DramaMeta>? _related;

  @override
  void initState() {
    super.initState();
    _loadRelated();
  }

  // the most popular dramas of the same first genre, topped up with the
  // most popular of the whole catalog when the genre has only a few
  Future<void> _loadRelated() async {
    final id = widget.dramaMeta.dramaId ?? '';
    final cached = _relatedCache[id];
    if (cached != null) {
      _related = cached;
      return;
    }
    Future<List<DramaMeta>> page(String? tag) async {
      final res = await Request.rpc(GET_DRAMA_CATALOG, {
        'p_sort': 'popular',
        'p_tag': tag,
        'p_page_size': 13,
        'p_include_adult': await ageGate.includeAdult(),
      });
      return (res is List ? res : const [])
          .map((e) => DramaMeta.fromJson(e as Map<String, dynamic>))
          .toList();
    }

    try {
      final tags = widget.dramaMeta.tags;
      final related = <DramaMeta>[];
      final seen = <String?>{id};
      void add(List<DramaMeta> dramas) {
        for (final d in dramas) {
          if (related.length < 12 && seen.add(d.dramaId)) {
            related.add(d);
          }
        }
      }

      if (tags.isNotEmpty) {
        add(await page(tags.first));
      }
      if (related.length < 6) {
        add(await page(null));
      }
      _relatedCache[id] = related;
      if (mounted) {
        setState(() => _related = related);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _related = const []);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final meta = widget.dramaMeta;
    final description = (meta.dramaDescription ?? '').trim();
    final related = _related;
    return ListView(
      key: const Key('drama-details'),
      controller: widget.controller,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.network(meta.dramaCoverUrl ?? '',
                width: 112,
                height: 150,
                fit: BoxFit.cover,
                cacheWidth: 336,
                errorBuilder: (_, __, ___) =>
                    Container(width: 112, height: 150, color: kSurface)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(meta.dramaTitle ?? '',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 18,
                          height: 1.3,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Row(children: [
                    AgeBadge(dramaMeta: meta, fontSize: 12),
                    const SizedBox(width: 8),
                    if ((meta.dramaLength ?? 0) > 0)
                      Text(l10n.episodesCount(meta.dramaLength!),
                          style: const TextStyle(
                              fontSize: 13, color: Colors.white70)),
                  ]),
                  const SizedBox(height: 6),
                  Row(children: [
                    const Icon(Icons.play_arrow_rounded,
                        size: 16, color: Colors.white54),
                    Text(l10n.compactCount(meta.dramaPlayTimes ?? 0),
                        style: const TextStyle(
                            fontSize: 13, color: Colors.white54)),
                  ]),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final tag in meta.tags)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: kSurface,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(tag,
                            style: const TextStyle(
                                fontSize: 12, color: Colors.white70)),
                      ),
                  ]),
                ]),
          ),
        ]),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              key: const Key('drama-details-watch'),
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(l10n.watchNow),
            ),
          ),
          const SizedBox(width: 10),
          FavoriteButton(dramaId: meta.dramaId!),
        ]),
        if (description.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(description,
              style: const TextStyle(
                  fontSize: 15, height: 1.5, color: Colors.white)),
        ],
        const SizedBox(height: 24),
        Text(l10n.relatedDramas,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        if (related == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (related.isEmpty)
          Text(l10n.homeTabEmpty,
              style: const TextStyle(color: Colors.white54))
        else
          LayoutBuilder(builder: (context, constraints) {
            const gap = 8.0;
            final width = (constraints.maxWidth - 2 * gap) / 3;
            return Wrap(
              key: const Key('related-dramas'),
              spacing: gap,
              runSpacing: 14,
              children: [
                for (final d in related)
                  _RelatedTile(dramaMeta: d, width: width),
              ],
            );
          }),
      ],
    );
  }
}

class _RelatedTile extends StatelessWidget {
  const _RelatedTile({required this.dramaMeta, required this.width});

  final DramaMeta dramaMeta;
  final double width;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: Key('related-${dramaMeta.dramaId}'),
      onTap: () {
        // close the details; the new player goes on top of the paused one,
        // so back returns to it
        final navigator = Navigator.of(context);
        navigator.pop();
        navigator.pushNamed('/drama_player',
            arguments: {'dramaMeta': dramaMeta, 'resume': true});
      },
      child: SizedBox(
        width: width,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AspectRatio(
            aspectRatio: 3 / 4,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Stack(fit: StackFit.expand, children: [
                Image.network(dramaMeta.dramaCoverUrl ?? '',
                    fit: BoxFit.cover,
                    cacheWidth: 360,
                    errorBuilder: (_, __, ___) =>
                        Container(color: kSurface)),
                Positioned(
                    right: 3, top: 3, child: AgeBadge(dramaMeta: dramaMeta)),
              ]),
            ),
          ),
          const SizedBox(height: 4),
          Text(dramaMeta.dramaTitle ?? '',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, height: 1.3)),
        ]),
      ),
    );
  }
}
