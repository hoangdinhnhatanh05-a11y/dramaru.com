import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/media_language_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';

// CC on the video, like YouTube: on = the subtitles of the language being
// heard show by themselves, on this and every next episode that has them
// (mediaLanguage keeps the choice on the device). Shown only for episodes
// with subtitles.
class SubtitlesButton extends StatelessWidget {
  const SubtitlesButton({super.key, required this.size, required this.fontSize});

  final double size;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: mediaLanguage,
      builder: (context, _) {
        final on = mediaLanguage.subtitlesOn;
        return Semantics(
          button: true,
          toggled: on,
          label: context.l10n.mediaSubtitles,
          child: GestureDetector(
            key: const Key('subtitles-button'),
            behavior: HitTestBehavior.opaque,
            onTap: () => mediaLanguage.setSubtitlesOn(!on),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  on ? Icons.closed_caption : Icons.closed_caption_off_outlined,
                  size: size,
                  color: on ? Colors.white : Colors.white.withValues(alpha: 0.75),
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
                      color: on ? Colors.white : Colors.white.withValues(alpha: 0.75),
                      shadows: const [Shadow(blurRadius: 4, color: Color(0x80000000))],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// Bottom sheet of a dubbed episode: the language heard (one row per audio
// track) and a subtitles switch. Choosing applies at once to the playing
// episode and every next one (mediaLanguage), without leaving the sheet.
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
                    for (final t in tracks)
                      InkWell(
                        key: Key('audio-lang-${t.lang}'),
                        onTap: () => mediaLanguage.setAudioLang(t.lang),
                        child: Container(
                          color: t.lang == current?.lang
                              ? Colors.white.withValues(alpha: 0.12)
                              : Colors.transparent,
                          height: 48,
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(t.name,
                                    style: const TextStyle(
                                        fontSize: 15, color: Colors.white)),
                              ),
                              if (t.lang == current?.lang)
                                const Icon(Icons.check,
                                    color: Colors.white, size: 20),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Divider(height: 1, color: Colors.white.withValues(alpha: 0.12)),
              SwitchListTile(
                key: const Key('subtitles-switch'),
                value: mediaLanguage.subtitlesOn,
                // the current language may have no subtitles: the switch
                // still remembers the choice for episodes that have them
                onChanged: mediaLanguage.setSubtitlesOn,
                title: Text(context.l10n.mediaSubtitles,
                    style: TextStyle(
                        fontSize: 15,
                        color: videoController.hasSubtitles
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.5))),
                activeThumbColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              ),
            ],
          ),
        );
      },
    );
  }
}
