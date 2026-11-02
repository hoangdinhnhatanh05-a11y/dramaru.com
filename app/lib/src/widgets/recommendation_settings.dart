import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';

class RecommendationSettings extends StatefulWidget {
  const RecommendationSettings({super.key, this.enabled, this.save});
  final ValueNotifier<bool>? enabled;
  final Future<bool> Function(bool)? save;
  @override
  State<RecommendationSettings> createState() => _RecommendationSettingsState();
}

class _RecommendationSettingsState extends State<RecommendationSettings> {
  bool _saving = false;
  Future<void> _set(bool value) async {
    setState(() => _saving = true);
    final l10n = context.l10n;
    try {
      final synced = await (widget.save ?? consent.setRecommendations)(value);
      if (!synced && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.recoSavedLater)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.somethingWentWrong)));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: widget.enabled ?? consent.recommendationsEnabled,
        builder: (context, value, _) => SwitchListTile(
          key: const Key('recommendations-switch'),
          secondary: const Icon(Icons.auto_awesome_outlined),
          title: Text(context.l10n.recoSettingsTitle),
          subtitle: Text(context.l10n.recoSettingsHint),
          value: value,
          onChanged: _saving ? null : _set,
        ),
      );
}
