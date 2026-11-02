import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/age_gate_service.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'package:phim_ngan_ai/src/widgets/drama_grid.dart';

class ForYouShelf extends StatefulWidget {
  const ForYouShelf({super.key});
  @override
  State<ForYouShelf> createState() => _ForYouShelfState();
}

class _ForYouShelfState extends State<ForYouShelf> {
  List<DramaMeta> _items = [];
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    consent.recommendationChanges.addListener(_load);
    ageGate.addListener(_load);
    account.addListener(_load);
    _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    if (!consent.recommendationsEnabled.value) {
      if (mounted) setState(() => _items = []);
      return;
    }
    try {
      final result = await Request.rpc('get_for_you',
          {'p_limit': 20, 'p_include_adult': await ageGate.includeAdult()});
      if (mounted && generation == _generation) {
        setState(() => _items =
            (result as List).map((e) => DramaMeta.fromJson(e)).toList());
      }
    } catch (_) {
      if (mounted && generation == _generation) setState(() => _items = []);
    }
  }

  @override
  void dispose() {
    consent.recommendationChanges.removeListener(_load);
    ageGate.removeListener(_load);
    account.removeListener(_load);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: consent.recommendationsEnabled,
        builder: (context, enabled, _) => !enabled || _items.isEmpty
            ? const SizedBox.shrink()
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Text(context.l10n.recoForYou,
                        style: const TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w700))),
                SizedBox(
                    height: 215 *
                        MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.5),
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: _items.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (context, i) => SizedBox(
                          width: 116,
                          child: DramaCoverTile(dramaMeta: _items[i])),
                    )),
              ]),
      );
}
