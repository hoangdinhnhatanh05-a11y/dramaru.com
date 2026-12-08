import 'dart:async';
import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/playback_settings_service.dart';
import 'package:phim_ngan_ai/src/theme.dart';

Future<void> showEpisodeEndSettingSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: kSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) {
      final l10n = ctx.l10n;
      return SafeArea(
        child: ListenableBuilder(
          listenable: playbackSettings,
          builder: (context, _) {
            final replay = playbackSettings.replayOnEnd;
            return Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                    child: Text(
                      l10n.episodeEndSettingTitle,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    key: const Key('episode-end-next'),
                    title: Text(l10n.episodeEndNext),
                    subtitle: Text(
                      l10n.episodeEndNextHint,
                      style: const TextStyle(color: kMuted),
                    ),
                    trailing: !replay
                        ? const Icon(Icons.check, color: kAccent)
                        : null,
                    onTap: () {
                      unawaited(
                          playbackSettings.setAction(EpisodeEndAction.next));
                      Navigator.pop(ctx);
                    },
                  ),
                  ListTile(
                    key: const Key('episode-end-replay'),
                    title: Text(l10n.episodeEndReplay),
                    subtitle: Text(
                      l10n.episodeEndReplayHint,
                      style: const TextStyle(color: kMuted),
                    ),
                    trailing: replay
                        ? const Icon(Icons.check, color: kAccent)
                        : null,
                    onTap: () {
                      unawaited(
                          playbackSettings.setAction(EpisodeEndAction.replay));
                      Navigator.pop(ctx);
                    },
                  ),
                ],
              ),
            );
          },
        ),
      );
    },
  );
}
