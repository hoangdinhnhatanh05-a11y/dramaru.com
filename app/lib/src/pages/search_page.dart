import 'dart:async';
import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/theme.dart';
import 'package:phim_ngan_ai/src/widgets/drama_grid.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.search});
  final Future<List<DramaMeta>> Function(String)? search;

  static const routeName = '/search';

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<DramaMeta>? _results;
  bool _loading = false;
  bool _failed = false;
  int _request = 0;

  void _onChanged(String value) {
    _debounce?.cancel();
    _request++;
    setState(() {
      _results = null;
      _failed = false;
      _loading = value.trim().isNotEmpty;
    });
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(value));
  }

  Future<void> _search(String query) async {
    if (!mounted) return;
    _debounce?.cancel();
    final request = ++_request;
    if (query.trim().isEmpty) {
      setState(() {
        _results = null;
        _loading = false;
        _failed = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final results = await (widget.search ?? library.search)(query);
      if (mounted && request == _request) {
        setState(() => _results = results);
      }
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _onChanged,
          onSubmitted: _search,
          decoration: InputDecoration(
            hintText: context.l10n.searchHint,
            filled: true,
            fillColor: kSurface,
            isDense: true,
            prefixIcon: const Icon(Icons.search),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
                borderSide: BorderSide.none),
          ),
        ),
        actions: const [SizedBox(width: 16)],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_failed) {
      return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(context.l10n.somethingWentWrong),
        TextButton(
            onPressed: () => _search(_controller.text),
            child: Text(context.l10n.retry)),
      ]));
    }
    if (_loading && _results == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final results = _results;
    if (results == null) {
      return Center(
          child: Text(context.l10n.searchPrompt,
              style: const TextStyle(color: kMuted)));
    }
    if (results.isEmpty) {
      return Center(child: Text(context.l10n.searchNoResults));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [DramaGrid(dramas: results)],
    );
  }
}
