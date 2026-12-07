import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'package:phim_ngan_ai/src/theme.dart';

// "16+" on drama covers (436-ФЗ age mark); nothing when the server sent no
// rating.
class AgeBadge extends StatelessWidget {
  const AgeBadge({super.key, required this.dramaMeta, this.fontSize = 10});

  final DramaMeta dramaMeta;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final age = dramaMeta.ageRating;
    if (age == null) {
      return const SizedBox.shrink();
    }
    return Container(
      key: Key('age-badge-${dramaMeta.dramaId}'),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Colors.white70, width: 0.8),
      ),
      child: Text(
        context.l10n.ageRatingMark(age),
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
            fontSize: fontSize,
            height: 1.2,
            fontWeight: FontWeight.w700,
            color: Colors.white),
      ),
    );
  }
}

// The age mark in the corner of the frame during the first seconds of each
// episode, as 436-ФЗ asks for video shown online: the first 5 s of the
// episode, and the first 5 s of playback when the viewer resumes mid-episode.
class PlayerAgeMark extends StatefulWidget {
  const PlayerAgeMark({super.key, required this.videoController});

  static const shownFor = Duration(seconds: 5);

  final VideoController videoController;

  @override
  State<PlayerAgeMark> createState() => _PlayerAgeMarkState();
}

class _PlayerAgeMarkState extends State<PlayerAgeMark> {
  Timer? _timer;
  // the first seconds after playback started on this page
  bool _startWindow = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    widget.videoController.addListener(_onVideo);
  }

  @override
  void dispose() {
    widget.videoController.removeListener(_onVideo);
    _timer?.cancel();
    super.dispose();
  }

  void _onVideo() {
    final controller = widget.videoController;
    if (!controller.didStartToPlay) {
      // released far away in the feed: show again when it plays again
      _started = false;
      return;
    }
    if (_started || controller.getPlayStatus() != PlaybackState.playing) {
      return;
    }
    _started = true;
    _timer?.cancel();
    setState(() => _startWindow = true);
    _timer = Timer(PlayerAgeMark.shownFor, () {
      if (mounted) {
        setState(() => _startWindow = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(
          [widget.videoController, widget.videoController.progress]),
      builder: (context, _) {
        final controller = widget.videoController;
        final meta = controller.dramaMeta;
        final visible = meta?.ageRating != null &&
            !controller.isVip &&
            controller.didStartToPlay &&
            (_startWindow || controller.position < PlayerAgeMark.shownFor);
        return IgnorePointer(
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: const Duration(milliseconds: 300),
            child: meta == null
                ? const SizedBox.shrink()
                : AgeBadge(dramaMeta: meta, fontSize: 14),
          ),
        );
      },
    );
  }
}

// Shown instead of the player when an 18+ drama is opened on a device where
// nobody has confirmed their age yet.
class AdultGate extends StatelessWidget {
  const AdultGate({super.key, required this.onConfirm, required this.onBack});

  final VoidCallback onConfirm;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          key: const Key('adult-gate'),
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 72,
              height: 72,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: kAccent, width: 3),
              ),
              child: Text(l10n.ageRatingMark(18),
                  style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: Colors.white)),
            ),
            const SizedBox(height: 20),
            Text(l10n.adultGateTitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Colors.white)),
            const SizedBox(height: 10),
            Text(l10n.adultGateBody,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 15, height: 1.4, color: Colors.white70)),
            const SizedBox(height: 28),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('adult-gate-confirm'),
                onPressed: onConfirm,
                child: Text(l10n.adultGateConfirm),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              key: const Key('adult-gate-back'),
              onPressed: onBack,
              child: Text(l10n.adultGateBack,
                  style: const TextStyle(color: Colors.white70)),
            ),
          ]),
        ),
      ),
    );
  }
}
