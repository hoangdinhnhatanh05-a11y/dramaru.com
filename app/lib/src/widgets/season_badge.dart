import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';

// "Сезон 2" on the cover of the second and later seasons of a drama;
// nothing for single-season dramas and the first season.
class SeasonBadge extends StatelessWidget {
  const SeasonBadge({super.key, required this.dramaMeta, this.fontSize = 11});

  final DramaMeta dramaMeta;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    if (!dramaMeta.isLaterSeason) {
      return const SizedBox.shrink();
    }
    return Container(
      key: Key('season-badge-${dramaMeta.dramaId}'),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Colors.white38, width: 0.5),
      ),
      child: Text(
        context.l10n.seasonNumber(dramaMeta.seasonNumber!),
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
            fontSize: fontSize,
            height: 1.2,
            fontWeight: FontWeight.w600,
            color: Colors.white),
      ),
    );
  }
}
