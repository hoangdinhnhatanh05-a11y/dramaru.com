import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/comment_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/service/comment_service.dart';
import "package:flutter_screenutil/flutter_screenutil.dart";
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/common.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/avatar.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';

class CommentsDrawContent extends StatefulWidget {
  const CommentsDrawContent({super.key, required this.comments});

  final Comments comments;
  @override
  State<CommentsDrawContent> createState() => _CommentsDrawContentState();
}

class _CommentsDrawContentState extends State<CommentsDrawContent> {
  late TextEditingController _textEditingController;

  LoadStatus _loadStatus = LoadStatus.LOADING;

  // comments are not deletable yet, so no comment is marked as "mine"
  final int uid = -1;
  @override
  void initState() {
    super.initState();
    _textEditingController = TextEditingController();
    _loadComments();
  }

  _loadComments() async {
    RequestStatus result;
    try {
      result = await widget.comments.loadComments();
    } catch (e) {
      result = RequestStatus.FAILED;
    }
    if (result == RequestStatus.SUCCESS) {
      _loadStatus = LoadStatus.SUCCESS;
    } else {
      _loadStatus = LoadStatus.FAILED;
    }
    setState(() {});
  }

  onSubmitted(String? value) async {
    final content = value?.trim() ?? '';
    if (content.isEmpty) {
      return;
    }
    final l10n = context.l10n;
    try {
      await widget.comments.post(content);
    } catch (e) {
      Fluttertoast.showToast(msg: l10n.commentSendFailed);
      return;
    }
    widget.comments.comments.insert(
        0,
        Comment(
          content: content,
          createTime: DateTime.now().toString(),
          like: 0,
          name: account.displayName ?? l10n.commentAuthorYou,
        ));
    _textEditingController.clear();
    setState(() {});
  }

  toggleLike(int index) {
    setState(() {
      final incAmount = widget.comments.comments[index].liked ? -1 : 1;
      widget.comments.comments[index].like =
          widget.comments.comments[index].like! + incAmount;
      widget.comments.comments[index].liked =
          !widget.comments.comments[index].liked;
    });
  }

  showTip() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text(context.l10n.commentRulesTitle),
          content: Text(context.l10n.commentRulesBody),
          actions: <Widget>[
            TextButton(
              child: Text(context.l10n.close),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        );
      },
    );
  }

  delete(int index) {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text(context.l10n.commentDeleteTitle),
          content: Text(context.l10n.commentDeleteBody),
          actions: <Widget>[
            TextButton(
              child: Text(context.l10n.cancel),
              onPressed: () => Navigator.of(context).pop(),
            ),
            TextButton(
              child: Text(context.l10n.delete),
              onPressed: () {
                setState(() {
                  widget.comments.comments.removeAt(index);
                });
                Navigator.of(context).pop(true);
              },
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
        child: Container(
            color: Colors.white,
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).viewInsets.bottom,
            ),
            child: Column(children: [
              Container(
                height: 52,
                padding: EdgeInsets.symmetric(horizontal: 16.w),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(
                      bottom: BorderSide(
                          color: Color.fromRGBO(235, 235, 235, 1), width: 1)),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(4)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    GestureDetector(
                      onTap: showTip,
                      child: const Icon(Icons.help_outline,
                          color: Color.fromRGBO(136, 139, 144, 1)),
                    ),
                    Center(
                      child: Text(
                        context.l10n.commentsCount(widget.comments.commentCount),
                        style: const TextStyle(
                            fontSize: 16,
                            height: 24 / 16,
                            fontWeight: FontWeight.w500,
                            color: Color.fromRGBO(12, 13, 15, 1)),
                      ),
                    ),
                    GestureDetector(
                      onTap: () {
                        Navigator.pop(context);
                      },
                      child: const Icon(Icons.close,
                          color: Color.fromRGBO(12, 13, 15, 1)),
                    ),
                  ],
                ),
              ),
              Builder(builder: (context) {
                if (_loadStatus == LoadStatus.SUCCESS) {
                  return Expanded(
                    child: Column(
                      children: [
                        Expanded(
                          child: _buildComments(),
                        ),
                        _buildInput(),
                      ],
                    ),
                  );
                } else if (_loadStatus == LoadStatus.LOADING) {
                  return const Expanded(
                      child: Center(child: CircularProgressIndicator()));
                }
                return Expanded(
                    child: Center(
                        child: Text(context.l10n.loadFailed,
                            style: const TextStyle(
                                color: Color.fromRGBO(128, 131, 138, 1)))));
              })
            ])));
  }

  _buildComments() {
    return ListView.builder(
        itemCount: widget.comments.comments.length,
        itemBuilder: (context, index) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 12, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: SizedBox(
                    height: 36,
                    width: 36,
                    child: CircleAvatar(
                      backgroundImage: AssetImage(getAvatarUrl(
                          widget.comments.comments[index].name ?? '')),
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.comments.comments[index].name ?? '',
                          style: const TextStyle(
                              fontSize: 14,
                              height: 16 / 14,
                              color: Color.fromRGBO(128, 131, 138, 1)),
                        ),
                        Text(
                          widget.comments.comments[index].content ?? '',
                          style: const TextStyle(
                              fontSize: 14,
                              height: 20 / 14,
                              color: Color.fromRGBO(2, 8, 20, 1)),
                        ),
                        Row(
                          children: [
                            Text(
                              context.l10n.shortDate(DateTime.parse(
                                  widget.comments.comments[index].createTime!)),
                              style: const TextStyle(
                                  color: Color.fromRGBO(128, 131, 138, 1),
                                  fontSize: 12,
                                  height: 16 / 12),
                            ),
                            if (widget.comments.comments[index].uid == uid)
                              GestureDetector(
                                onTap: () => delete(index),
                                child: Row(
                                  children: [
                                    const Padding(
                                      padding:
                                          EdgeInsets.only(left: 12, right: 4),
                                      child: Icon(
                                        Icons.delete,
                                        size: 14,
                                        color: Color.fromRGBO(78, 89, 105, 1),
                                      ),
                                    ),
                                    Text(
                                      context.l10n.delete,
                                      style: const TextStyle(
                                          color: Color.fromRGBO(78, 89, 105, 1),
                                          fontSize: 12,
                                          height: 16 / 12),
                                    ),
                                  ],
                                ),
                              )
                          ],
                        ),
                      ]),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      GestureDetector(
                        onTap: () => toggleLike(index),
                        child: Image.asset(
                          widget.comments.comments[index].liked
                              ? 'assets/minidrama/common/like.png'
                              : 'assets/minidrama/common/unlikeComment.png',
                          height: 20,
                          width: 20,
                        ),
                      ),
                      Text(
                          context.l10n.compactCount(
                              widget.comments.comments[index].like ?? 0),
                          style: const TextStyle(
                              fontSize: 12,
                              height: 16 / 12,
                              color: Color.fromRGBO(128, 131, 138, 1)))
                    ],
                  ),
                )
              ],
            ),
          );
        });
  }

  _buildInput() {
    const inputBorder = OutlineInputBorder(
        borderSide: BorderSide(color: Color.fromRGBO(201, 205, 212, 1)),
        borderRadius: BorderRadius.all(Radius.circular(16)));
    return Container(
      height: 44,
      decoration: const BoxDecoration(
        border: Border(
            top: BorderSide(color: Color.fromRGBO(235, 235, 235, 1), width: 1)),
        color: Colors.white,
      ),
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
      child: TextFormField(
          style: const TextStyle(
              fontSize: 14,
              height: 20 / 14,
              color: Color.fromRGBO(2, 8, 20, 1)),
          decoration: InputDecoration(
              contentPadding:
                  const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
              hintText: context.l10n.commentHint,
              hintStyle: const TextStyle(
                  fontSize: 14, color: Color.fromRGBO(163, 167, 173, 1)),
              filled: true,
              fillColor: const Color.fromRGBO(245, 245, 245, 1),
              border: inputBorder,
              enabledBorder: inputBorder,
              disabledBorder: inputBorder,
              focusedBorder: inputBorder,
              suffixIcon: const Icon(
                Icons.emoji_emotions_outlined,
                color: Colors.grey,
              )),
          autofocus: false,
          textInputAction: TextInputAction.send,
          onFieldSubmitted: onSubmitted,
          onTapOutside: (event) {
            FocusScope.of(context).unfocus();
          },
          controller: _textEditingController),
    );
  }
}
