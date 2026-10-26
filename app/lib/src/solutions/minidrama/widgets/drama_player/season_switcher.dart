import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/theme.dart';

int _numberOf(List<DramaMeta> seasons, DramaMeta season) =>
    season.seasonNumber ??
    seasons.indexWhere((s) => s.dramaId == season.dramaId) + 1;

// The season after [current] in get_drama_seasons order, if any.
DramaMeta? nextSeasonOf(List<DramaMeta> seasons, DramaMeta current) {
  final index = seasons.indexWhere((s) => s.dramaId == current.dramaId);
  return index >= 0 && index + 1 < seasons.length ? seasons[index + 1] : null;
}

// "Сезон 1 · Сезон 2 …" in the player of a drama with several seasons; the
// season on screen is highlighted, another one opens at its episode 1.
class SeasonSwitcher extends StatelessWidget {
  const SeasonSwitcher(
      {super.key,
      required this.seasons,
      required this.current,
      required this.onSelected});

  final List<DramaMeta> seasons;
  final DramaMeta current;
  final ValueChanged<DramaMeta> onSelected;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      key: const Key('season-switcher'),
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (final (i, season) in seasons.indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          _chip(context, season),
        ],
      ]),
    );
  }

  Widget _chip(BuildContext context, DramaMeta season) {
    final selected = season.dramaId == current.dramaId;
    final number = _numberOf(seasons, season);
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        key: Key('season-chip-$number'),
        onTap: selected ? null : () => onSelected(season),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? kAccent : Colors.black.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: selected ? kAccent : Colors.white38),
          ),
          child: Text(
            context.l10n.seasonNumber(number),
            style: TextStyle(
                fontSize: 13,
                height: 1.2,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: Colors.white),
          ),
        ),
      ),
    );
  }
}

// Shown when the last episode of a season has finished: opens episode 1 of
// the next season.
class NextSeasonOffer extends StatelessWidget {
  const NextSeasonOffer(
      {super.key,
      required this.seasons,
      required this.current,
      required this.onNext});

  final List<DramaMeta> seasons;
  final DramaMeta current;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Center(
      child: Container(
        key: const Key('next-season-offer'),
        margin: const EdgeInsets.symmetric(horizontal: 32),
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.75),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.check_circle_outline, color: Colors.white, size: 36),
          const SizedBox(height: 10),
          Text(
            l10n.seasonFinished(_numberOf(seasons, current)),
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            key: const Key('next-season'),
            onPressed: onNext,
            icon: const Icon(Icons.skip_next),
            label: Text(l10n.nextSeason),
          ),
        ]),
      ),
    );
  }
}
