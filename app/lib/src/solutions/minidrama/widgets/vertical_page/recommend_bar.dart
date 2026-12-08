import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/widgets/cover_image.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/service/drama_service.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/utils.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';

class RecommendBar extends StatefulWidget {
  const RecommendBar({
    super.key,
    required this.videoController,
  });

  final VideoController videoController;

  @override
  State<RecommendBar> createState() => _RecommendBarState();
}

class _RecommendBarState extends State<RecommendBar> {
  late DramaService _dramaService;

  @override
  void initState() {
    super.initState();
    _dramaService =
        DramaService(dramaId: widget.videoController.dramaMeta!.dramaId!);
  }

  gotoPlayer(int order) {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    widget.videoController.markFeedOpen();
    final handoffCurrent = order == widget.videoController.videoMeta.order &&
        !(widget.videoController.dramaMeta?.isAdult ?? false);
    if (!handoffCurrent) {
      widget.videoController.pause();
    }
    Navigator.pushNamed(context, '/drama_player', arguments: {
      'order': order,
      'dramaMeta': widget.videoController.dramaMeta,
      'currentTime': widget.videoController.position.inSeconds,
      'handoff': widget.videoController,
    });
  }

  _showRecommend() async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final order = await showModalBottomSheet<int>(
      backgroundColor: const Color.fromRGBO(0, 0, 0, 1),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(4)),
      ),
      scrollControlDisabledMaxHeightRatio: 0.7,
      context: context,
      builder: (BuildContext context) {
        return SafeArea(
          child: SizedBox(
            width: double.infinity,
            child: Column(children: [
              Stack(children: [
                Container(
                  padding: EdgeInsets.symmetric(vertical: 12.w),
                  child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        const Image(
                          image:
                              AssetImage('assets/minidrama/common/union.png'),
                          width: 12,
                          height: 12,
                        ),
                        SizedBox(width: 4.w),
                        Text(
                          context.l10n.episodeList,
                          style: const TextStyle(
                            fontSize: 14,
                            height: 20 / 14,
                            fontWeight: FontWeight.w500,
                            color: Color.fromRGBO(255, 255, 255, 0.9),
                          ),
                        ),
                      ]),
                ),
                Positioned(
                  right: 16.w,
                  top: 8.w,
                  child: GestureDetector(
                    onTap: () {
                      Navigator.pop(context);
                    },
                    child: Container(
                      padding: const EdgeInsets.all(8.0).w,
                      child: Icon(
                        Icons.close,
                        color: Colors.white,
                        size: 18.w,
                      ),
                    ),
                  ),
                )
              ]),
              Expanded(
                  child: !_dramaService.dramaList!.isEmpty
                      ? _renderDramaList(context)
                      : FutureBuilder(
                          future: _dramaService.loadDramaList(),
                          builder: (context, snapshot) {
                            if (snapshot.hasError) {
                              return Center(
                                  child: Text(context.l10n.loadFailedTryLater));
                            }
                            if (snapshot.connectionState ==
                                ConnectionState.done) {
                              return _renderDramaList(context);
                            }
                            return const Center(
                                child: CircularProgressIndicator(
                              color: Colors.white70,
                            ));
                          }))
            ]),
          ),
        );
      },
    );
    if (order != null) gotoPlayer(order);
  }

  _renderDramaList(BuildContext sheetContext) {
    return ListView.builder(
      itemCount: _dramaService.dramaList!.length,
      itemBuilder: (context, index) {
        final item = _dramaService.getDramaItemByIndex(index);
        return GestureDetector(
          onTap: () {
            if (ModalRoute.of(sheetContext)?.isCurrent != true) return;
            Navigator.pop(sheetContext, item.videoMeta.order!);
          },
          child: Container(
              padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 10.w),
              color: item!.videoMeta.vid == widget.videoController.videoMeta.vid
                  ? const Color.fromRGBO(255, 255, 255, 0.12)
                  : null,
              height: 104.w,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4.0),
                    child: CoverImage(
                      item.videoMeta.coverUrl,
                      width: 64.w,
                      height: 84.w,
                    ),
                  ),
                  SizedBox(width: 12.w),
                  Expanded(
                      child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8.0).w,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [
                        Text(
                          '${item.videoMeta.caption!}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            height: 20 / 14,
                            fontWeight: FontWeight.w500,
                            color: Colors.white,
                          ),
                        ),
                        SizedBox(height: 10.w),
                        Row(
                          children: [
                            if (item.videoMeta.duration != null) ...[
                              Text(
                                  formatSeconds(
                                      item.videoMeta.duration!.toInt()),
                                  style: const TextStyle(
                                    color: Color.fromRGBO(115, 122, 135, 1),
                                    fontSize: 14,
                                    height: 20 / 14,
                                  )),
                              SizedBox(width: 4.w),
                            ],
                            Image(
                              image: const AssetImage(
                                  'assets/minidrama/common/fire.png'),
                              width: 12.w,
                              height: 12.w,
                            ),
                            SizedBox(width: 4.w),
                            Text(
                              context.l10n
                                  .compactCount(item.videoMeta.playTimes!),
                              style: const TextStyle(
                                color: Color.fromRGBO(115, 122, 135, 1),
                                fontSize: 14,
                                height: 20 / 14,
                              ),
                            ),
                          ],
                        )
                      ],
                    ),
                  ))
                ],
              )),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      bottom: 12.w,
      left: 0,
      right: 0,
      child: GestureDetector(
        onTap: _showRecommend,
        child: Container(
          color: const Color.fromRGBO(7, 8, 10, 0.40),
          padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 8.0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                  child: Row(
                children: [
                  Container(
                    padding: EdgeInsets.all(2.w),
                    child: const Image(
                      image: AssetImage(
                        'assets/minidrama/common/union.png',
                      ),
                      width: 12,
                      height: 12,
                    ),
                  ),
                  SizedBox(width: 4.w),
                  Flexible(
                    child: Text(
                      context.l10n.wholeSeries(
                          widget.videoController.dramaMeta!.dramaLength ?? 0),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        height: 20 / 14,
                        fontWeight: FontWeight.w500,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              )),
              Icon(
                Icons.arrow_forward_ios,
                color: Colors.white,
                size: 12.w,
              )
            ],
          ),
        ),
      ),
    );
  }
}
