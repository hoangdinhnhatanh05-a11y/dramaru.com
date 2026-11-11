import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/pages/account_sheet.dart';
import 'package:phim_ngan_ai/src/theme.dart';

// "♡ В список": adds the drama to "Мой список".
class FavoriteButton extends StatefulWidget {
  const FavoriteButton({super.key, required this.dramaId});

  final String dramaId;

  @override
  State<FavoriteButton> createState() => _FavoriteButtonState();
}

class _FavoriteButtonState extends State<FavoriteButton> {
  bool? _favorite;

  @override
  void initState() {
    super.initState();
    library.isFavorite(widget.dramaId).then((value) {
      if (mounted) {
        setState(() => _favorite = value);
      }
    }).catchError((_) {});
  }

  Future<void> _toggle() async {
    if (!account.isRegistered) {
      // signing in from the player keeps the player open
      await showAccountSheet(context, AccountSheetMode.login, keepPage: true);
      return;
    }
    final l10n = context.l10n;
    final before = _favorite ?? false;
    setState(() => _favorite = !before);
    try {
      final now = await library.toggleFavorite(widget.dramaId);
      if (mounted) {
        setState(() => _favorite = now);
      }
      Fluttertoast.showToast(
          msg: now ? l10n.favoriteAddedToast : l10n.favoriteRemovedToast);
    } catch (_) {
      if (mounted) {
        setState(() => _favorite = before);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final favorite = _favorite ?? false;
    return GestureDetector(
      key: const Key('favorite-button'),
      onTap: _favorite == null ? null : _toggle,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.4),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(favorite ? Icons.favorite : Icons.favorite_border,
              size: 18, color: favorite ? kAccent : Colors.white),
          const SizedBox(width: 4),
          Text(favorite ? context.l10n.favoriteAdded : context.l10n.favoriteAdd,
              style: const TextStyle(color: Colors.white, fontSize: 13)),
        ]),
      ),
    );
  }
}
