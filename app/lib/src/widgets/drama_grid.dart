import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/theme.dart';
import 'package:phim_ngan_ai/src/widgets/age_badge.dart';
import 'package:phim_ngan_ai/src/widgets/season_badge.dart';

void openDrama(BuildContext context, DramaMeta dramaMeta,
    {int? order, int? seconds}) {
  Navigator.pushNamed(context, '/drama_player', arguments: {
    'dramaMeta': dramaMeta,
    // without an order the player resumes where the viewer stopped
    'order': order,
    'currentTime': seconds,
    'resume': order == null,
  });
}

class DramaCoverTile extends StatelessWidget {
  const DramaCoverTile(
      {super.key, required this.dramaMeta, this.caption, this.onTap});

  final DramaMeta dramaMeta;
  final String? caption;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap ?? () => openDrama(context, dramaMeta),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AspectRatio(
          aspectRatio: 3 / 4,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Stack(fit: StackFit.expand, children: [
              Image.network(dramaMeta.dramaCoverUrl ?? '',
                  fit: BoxFit.cover,
                  cacheWidth: 360,
                  errorBuilder: (_, __, ___) => Container(color: kSurface)),
              Positioned(
                  left: 4, top: 4, child: SeasonBadge(dramaMeta: dramaMeta)),
              Positioned(
                  right: 4, top: 4, child: AgeBadge(dramaMeta: dramaMeta)),
              if (caption != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(6, 12, 6, 4),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black87]),
                    ),
                    child: Text(caption!,
                        style: const TextStyle(fontSize: 12)),
                  ),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Text(dramaMeta.dramaTitle ?? '',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, height: 1.3)),
      ]),
    );
  }
}

class DramaGrid extends StatelessWidget {
  const DramaGrid({super.key, required this.dramas});

  final List<DramaMeta> dramas;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: dramas.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: 16,
          crossAxisSpacing: 10,
          childAspectRatio: 0.56),
      itemBuilder: (context, i) => DramaCoverTile(
        dramaMeta: dramas[i],
        caption: context.l10n.episodesCount(dramas[i].dramaLength ?? 0),
      ),
    );
  }
}
