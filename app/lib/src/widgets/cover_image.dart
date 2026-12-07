import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/theme.dart';

// Episode / drama cover. A drama added without a cover (cover_url may be null
// on both the episode and the drama) or a broken image link shows a dark
// placeholder instead of breaking the player build with a null check.
class CoverImage extends StatelessWidget {
  const CoverImage(this.url,
      {super.key, this.fit = BoxFit.cover, this.width, this.height});

  final String? url;
  final BoxFit fit;
  final double? width;
  final double? height;

  static ImageProvider provider(BuildContext context, String url) {
    final px = (MediaQuery.sizeOf(context).width *
            MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(1, 1080);
    return ResizeImage.resizeIfNeeded(px, null, NetworkImage(url));
  }

  static void precache(BuildContext context, String? url) {
    if (url == null || url.isEmpty) return;
    precacheImage(provider(context, url), context, onError: (_, __) {});
  }

  @override
  Widget build(BuildContext context) {
    final link = url;
    final placeholder = Container(
        key: const Key('cover-placeholder'),
        width: width,
        height: height,
        color: kSurface);
    if (link == null || link.isEmpty) return placeholder;
    return Image(
      image: CoverImage.provider(context, link),
      fit: fit,
      width: width,
      height: height,
      errorBuilder: (_, __, ___) => placeholder,
    );
  }
}
