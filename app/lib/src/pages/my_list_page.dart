import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/theme.dart';
import 'package:phim_ngan_ai/src/widgets/drama_grid.dart';
import 'package:phim_ngan_ai/src/widgets/account_required_prompt.dart';

// "Мой список" tab: dramas being watched and dramas the viewer saved.
class MyListPage extends StatefulWidget {
  const MyListPage({super.key, this.loadData, this.identity});
  final Future<(List<ContinueItem>, List<DramaMeta>)> Function()? loadData;
  final ValueListenable<String?>? identity;

  @override
  State<MyListPage> createState() => _MyListPageState();
}

class _MyListPageState extends State<MyListPage> {
  ValueListenable<String?> get _identity => widget.identity ?? account.identity;
  late Future<(List<ContinueItem>, List<DramaMeta>)> _data = _load();

  @override
  void initState() {
    super.initState();
    library.changes.addListener(_reload);
    _identity.addListener(_reload);
  }

  @override
  void dispose() {
    library.changes.removeListener(_reload);
    _identity.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _data = _load();
      });
    }
  }

  Future<(List<ContinueItem>, List<DramaMeta>)> _load() async {
    if (widget.loadData != null) return widget.loadData!();
    final results =
        await Future.wait([library.continueWatching(), library.myList()]);
    return (
      results[0] as List<ContinueItem>,
      results[1] as List<DramaMeta>,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.loadData == null && !account.isRegistered) {
      return const Center(child: AccountRequiredPrompt());
    }
    final l10n = context.l10n;
    final padding = MediaQuery.of(context).padding;
    return FutureBuilder(
      key: ValueKey(_identity.value),
      future: _data,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child:
                TextButton(onPressed: _reload, child: Text(l10n.myListReload)),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting ||
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final (watching, following) = snapshot.data!;
        return RefreshIndicator(
          onRefresh: () async {
            _reload();
            await _data;
          },
          child: ListView(
            padding: EdgeInsets.fromLTRB(16, padding.top + 16, 16, 24),
            children: [
              Text(l10n.myListTitle,
                  style: const TextStyle(
                      fontSize: 24, fontWeight: FontWeight.bold)),
              const SizedBox(height: 20),
              Text(l10n.myListWatching,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              if (watching.isEmpty)
                _Empty(l10n.myListWatchingEmpty)
              else
                SizedBox(
                  height: 210,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: watching.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (context, i) {
                      final item = watching[i];
                      return SizedBox(
                        width: 110,
                        child: DramaCoverTile(
                          dramaMeta: item.dramaMeta,
                          caption: l10n.episodeProgress(item.episodeNumber,
                              '${item.dramaMeta.dramaLength ?? '?'}'),
                          onTap: () => openDrama(context, item.dramaMeta,
                              order: item.episodeNumber,
                              seconds: item.positionSeconds),
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 24),
              Text(l10n.myListSaved,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              if (following.isEmpty)
                _Empty(l10n.myListSavedEmpty)
              else
                DramaGrid(dramas: following),
            ],
          ),
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      alignment: Alignment.center,
      decoration: BoxDecoration(
          color: kSurface, borderRadius: BorderRadius.circular(12)),
      child: Text(text,
          textAlign: TextAlign.center, style: const TextStyle(color: kMuted)),
    );
  }
}
