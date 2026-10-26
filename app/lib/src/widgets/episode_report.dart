import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/episode_report_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'package:phim_ngan_ai/src/theme.dart';

class EpisodeReportButton extends StatefulWidget {
  const EpisodeReportButton({super.key, required this.videoController});

  final VideoController videoController;

  @override
  State<EpisodeReportButton> createState() => _EpisodeReportButtonState();
}

class _EpisodeReportButtonState extends State<EpisodeReportButton> {
  bool _opening = false;

  Future<void> _open() async {
    final controller = widget.videoController;
    final episodeId = controller.videoMeta.vid;
    if (_opening || episodeId == null) return;
    setState(() => _opening = true);
    final resume = controller.getPlayStatus() == PlaybackState.playing;
    final position = controller.position.inSeconds;
    controller.pause();
    try {
      await showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        backgroundColor: kSurface,
        builder: (_) => EpisodeReportForm(
          episodeId: episodeId,
          dramaTitle: controller.dramaMeta?.dramaTitle ?? context.l10n.appTitle,
          episodeNumber: controller.videoMeta.order ?? 1,
          positionSeconds: position,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        if (resume &&
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed) {
          controller.play();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
        key: const Key('report-episode-button'),
        tooltip: context.l10n.reportEpisode,
        style: IconButton.styleFrom(
            backgroundColor: Colors.black38, foregroundColor: Colors.white),
        onPressed: _opening || widget.videoController.videoMeta.vid == null
            ? null
            : _open,
        icon: const Icon(Icons.flag_outlined, size: 20),
      );
}

class EpisodeReportForm extends StatefulWidget {
  const EpisodeReportForm({
    super.key,
    required this.episodeId,
    required this.dramaTitle,
    required this.episodeNumber,
    required this.positionSeconds,
    this.service,
  });

  final String episodeId;
  final String dramaTitle;
  final int episodeNumber;
  final int positionSeconds;
  final EpisodeReportService? service;

  @override
  State<EpisodeReportForm> createState() => _EpisodeReportFormState();
}

class _EpisodeReportFormState extends State<EpisodeReportForm> {
  final _details = TextEditingController();
  String _kind = 'playback';
  String? _error;
  bool _busy = false;
  bool _sent = false;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l10n = context.l10n;
    if (_kind == 'other' && _details.text.trim().isEmpty) {
      setState(() => _error = l10n.reportOtherRequired);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await (widget.service ?? episodeReports).submit(
        episodeId: widget.episodeId,
        kind: _kind,
        description: _details.text,
        positionSeconds: widget.positionSeconds,
      );
      if (mounted) setState(() => _sent = true);
    } on PostgrestException catch (e) {
      if (mounted) {
        setState(() => _error = switch (e.message) {
              'TOO_MANY_REPORTS' => l10n.reportRateLimited,
              'EPISODE_NOT_FOUND' => l10n.reportEpisodeGone,
              'BAD_REPORT_DESCRIPTION' => l10n.reportOtherRequired,
              _ => l10n.reportFailed,
            });
      }
    } catch (_) {
      if (mounted) setState(() => _error = l10n.reportFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final position =
        '${widget.positionSeconds ~/ 60}:${(widget.positionSeconds % 60).toString().padLeft(2, '0')}';
    final reasons = {
      'playback': l10n.reportPlayback,
      'audio': l10n.reportAudio,
      'subtitles': l10n.reportSubtitles,
      'wrong_episode': l10n.reportWrongEpisode,
      'other': l10n.reportOther,
    };
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          key: const Key('episode-report-form'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_sent ? l10n.reportSentTitle : l10n.reportEpisode,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
                '${widget.dramaTitle} · ${l10n.episodeNumber(widget.episodeNumber)}',
                style: const TextStyle(color: kMuted)),
            if (_sent) ...[
              const SizedBox(height: 16),
              Text(l10n.reportSentBody,
                  key: const Key('episode-report-success')),
              const SizedBox(height: 20),
              FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.close)),
            ] else ...[
              const SizedBox(height: 4),
              Text(l10n.reportPosition(position),
                  style: const TextStyle(color: kMuted)),
              const SizedBox(height: 20),
              DropdownButtonFormField<String>(
                key: const Key('episode-report-kind'),
                initialValue: _kind,
                isExpanded: true,
                decoration: InputDecoration(labelText: l10n.reportKind),
                items: [
                  for (final entry in reasons.entries)
                    DropdownMenuItem(value: entry.key, child: Text(entry.value))
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() {
                          _kind = value!;
                          _error = null;
                        }),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('episode-report-details'),
                controller: _details,
                enabled: !_busy,
                maxLength: 1000,
                minLines: 2,
                maxLines: 4,
                decoration: InputDecoration(
                    labelText: l10n.reportDetails,
                    hintText: l10n.reportDetailsHint),
              ),
              Text(l10n.reportPrivacyHint,
                  style: const TextStyle(color: kMuted, fontSize: 12)),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_error!,
                      key: const Key('episode-report-error'),
                      style: const TextStyle(color: kAccent)),
                ),
              const SizedBox(height: 20),
              FilledButton(
                key: const Key('episode-report-send'),
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? l10n.reportSending : l10n.reportSend),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
