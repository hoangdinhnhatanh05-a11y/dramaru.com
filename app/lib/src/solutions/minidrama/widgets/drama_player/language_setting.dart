import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/media_language_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';

// Opens the audio/subtitles sheet; subtitles are always on and cannot be
// turned off. Shown only for episodes with subtitles.
class SubtitlesButton extends StatelessWidget {
  const SubtitlesButton({
    super.key,
    required this.size,
    required this.fontSize,
    required this.onTap,
  });

  final double size;
  final double fontSize;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: context.l10n.mediaSubtitles,
      child: GestureDetector(
        key: const Key('subtitles-button'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.closed_caption,
              size: size,
              color: Colors.white,
              shadows: const [Shadow(blurRadius: 4, color: Color(0x80000000))],
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                context.l10n.mediaSubtitles,
                maxLines: 1,
                style: TextStyle(
                  fontSize: fontSize,
                  height: 1.2,
                  color: Colors.white,
                  shadows: const [
                    Shadow(blurRadius: 4, color: Color(0x80000000))
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showLanguageSheet(
    BuildContext context, VideoController controller) {
  return showModalBottomSheet<void>(
    backgroundColor: Colors.black,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(4)),
    ),
    context: context,
    isScrollControlled: true,
    builder: (BuildContext context) {
      return LanguageSetting(videoController: controller);
    },
  );
}

// Bottom sheet of a dubbed episode: independent sections for audio dub track
// and subtitle language (subtitles are always on). Choosing applies at once
// to the playing episode and every next one (mediaLanguage).
class LanguageSetting extends StatelessWidget {
  const LanguageSetting({super.key, required this.videoController});

  final VideoController videoController;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([videoController, mediaLanguage]),
      builder: (context, _) {
        final tracks = videoController.audioTracks;
        final current = videoController.currentTrack;
        final subtitles = videoController.subtitleTracks;
        final currentSub = videoController.currentSubtitle;
        final showAudio = tracks.length > 1;
        final showSubs = subtitles.isNotEmpty;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 40,
                child: Center(
                  child: Text(
                    context.l10n.mediaLanguageTitle,
                    style: TextStyle(
                      fontSize: 14,
                      height: 20 / 14,
                      color: Colors.white.withValues(alpha: 0.9),
                    ),
                  ),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (showAudio) ...[
                      _SectionHeader(title: context.l10n.mediaAudio),
                      for (final t in tracks)
                        _LangRow(
                          key: Key('audio-lang-${t.lang}'),
                          label: t.name,
                          selected: t.lang == current?.lang,
                          onTap: () => mediaLanguage.setAudioLang(t.lang),
                        ),
                    ],
                    if (showAudio && showSubs)
                      Divider(
                          height: 1,
                          color: Colors.white.withValues(alpha: 0.12)),
                    if (showSubs) ...[
                      _SectionHeader(title: context.l10n.mediaSubtitles),
                      for (final s in subtitles)
                        _LangRow(
                          key: Key('subtitle-lang-${s.lang}'),
                          label: s.name,
                          selected: s.lang == currentSub?.lang,
                          onTap: () => mediaLanguage.setSubtitleLang(s.lang),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          height: 16 / 12,
          color: Colors.white.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}

class _LangRow extends StatelessWidget {
  const _LangRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        color: selected
            ? Colors.white.withValues(alpha: 0.12)
            : Colors.transparent,
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(fontSize: 15, color: Colors.white),
              ),
            ),
            if (selected)
              const Icon(Icons.check, color: Colors.white, size: 20),
          ],
        ),
      ),
    );
  }
}
