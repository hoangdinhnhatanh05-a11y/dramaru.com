import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/age_gate_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';

class GenrePreferencesPage extends StatefulWidget {
  const GenrePreferencesPage(
      {super.key,
      required this.onDone,
      this.initial = const [],
      this.loadGenres,
      this.save});
  final VoidCallback onDone;
  final List<String> initial;
  final Future<List<String>> Function()? loadGenres;
  final Future<void> Function(List<String>)? save;

  @override
  State<GenrePreferencesPage> createState() => _GenrePreferencesPageState();
}

class _GenrePreferencesPageState extends State<GenrePreferencesPage> {
  List<String>? _genres;
  late final Set<String> _selected =
      widget.initial.map((t) => t.trim().toLowerCase()).toSet();
  bool _saving = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final tags = widget.loadGenres != null
          ? await widget.loadGenres!()
          : (await Request.rpc('get_drama_genres', {
              'p_limit': 30,
              'p_include_adult': await ageGate.includeAdult()
            }) as List)
              .cast<String>();
      if (mounted) setState(() => _genres = tags);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _save({bool skip = false}) async {
    setState(() => _saving = true);
    try {
      final tags = skip ? <String>[] : _selected.toList();
      if (widget.save != null) {
        await widget.save!(tags);
      } else {
        await Request.rpc('set_genre_prefs', {'p_tags': tags});
      }
      if (mounted) widget.onDone();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.somethingWentWrong)));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      key: const Key('genre-preferences-page'),
      appBar: AppBar(title: Text(l10n.recoGenresTitle)),
      body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(20), children: [
        Text(l10n.recoGenresHint),
        const SizedBox(height: 20),
        if (_failed)
          TextButton(onPressed: _load, child: Text(l10n.retry))
        else if (_genres == null)
          const Center(child: CircularProgressIndicator())
        else
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final tag in _genres!)
              FilterChip(
                  label: Text(tag),
                  selected: _selected.contains(tag.trim().toLowerCase()),
                  onSelected: _saving
                      ? null
                      : (value) {
                          final normalized = tag.trim().toLowerCase();
                          if (value && _selected.length >= 5) return;
                          setState(() => value
                              ? _selected.add(normalized)
                              : _selected.remove(normalized));
                        }),
          ]),
        const SizedBox(height: 24),
        FilledButton(
            key: const Key('reco-genres-save'),
            onPressed: _saving || _genres == null ? null : () => _save(),
            child: Text(l10n.recoSave)),
        TextButton(
            key: const Key('reco-genres-skip'),
            onPressed: _saving ? null : () => _save(skip: true),
            child: Text(l10n.recoSkip)),
      ])),
    );
  }
}
