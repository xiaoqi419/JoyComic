import 'package:flutter/material.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../../../foundation/reader_config.dart';
import '../../reader/providers/reader_provider.dart' hide ReaderImage;
import '../reader_v2_controller.dart';
import '../widgets/reader_v2_page_image.dart';

class ReaderV2Vertical extends StatefulWidget {
  const ReaderV2Vertical({
    super.key,
    required this.controller,
    required this.reader,
    required this.widthRatio,
    required this.physics,
  });

  final ReaderV2Controller controller;
  final ReaderProvider reader;
  final double widthRatio;
  final ScrollPhysics physics;

  @override
  State<ReaderV2Vertical> createState() => _ReaderV2VerticalState();
}

class _ReaderV2VerticalState extends State<ReaderV2Vertical> {
  late final ScrollController _scrollController;
  final TransformationController _transformController =
      TransformationController();
  final Object _scrollOwner = Object();
  TapDownDetails? _tapDown;
  TapDownDetails? _doubleTapDown;
  double _layoutWidth = 390;
  bool _isZoomed = false;
  int _anchorPage = 0;
  bool _adjustingScroll = false;

  @override
  void initState() {
    super.initState();
    _anchorPage = widget.reader.pageNo;
    _scrollController = ScrollController();
    _scrollController.addListener(_onScroll);
    widget.reader.attachVerticalScrollActions(
      _scrollOwner,
      VerticalReaderScrollActions(
        isAttached: () => _scrollController.hasClients,
        jumpToIndex: _jumpToIndex,
        scrollBy: _scrollBy,
        isAtTop: () =>
            _scrollController.hasClients &&
            _scrollController.position.pixels <=
                _scrollController.position.minScrollExtent + 1.0,
        isAtBottom: () =>
            _scrollController.hasClients &&
            _scrollController.position.pixels >=
                _scrollController.position.maxScrollExtent - 1.0,
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.reader.pageNo > 0) {
        _jumpToIndex(widget.reader.pageNo);
      }
    });
  }

  @override
  void didUpdateWidget(ReaderV2Vertical oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.reader, widget.reader)) {
      oldWidget.reader.detachVerticalScrollActions(_scrollOwner);
      widget.reader.attachVerticalScrollActions(
        _scrollOwner,
        VerticalReaderScrollActions(
          isAttached: () => _scrollController.hasClients,
          jumpToIndex: _jumpToIndex,
          scrollBy: _scrollBy,
          isAtTop: () =>
              _scrollController.hasClients &&
              _scrollController.position.pixels <=
                  _scrollController.position.minScrollExtent + 1.0,
          isAtBottom: () =>
              _scrollController.hasClients &&
              _scrollController.position.pixels >=
                  _scrollController.position.maxScrollExtent - 1.0,
        ),
      );
    }
    if (oldWidget.controller.session.traceId !=
        widget.controller.session.traceId) {
      _anchorPage = widget.reader.pageNo;
      _resetZoom();
    }
  }

  void _resetZoom() {
    if (_transformController.value != Matrix4.identity()) {
      _transformController.value = Matrix4.identity();
    }
    if (_isZoomed && mounted) {
      setState(() => _isZoomed = false);
    } else {
      _isZoomed = false;
    }
  }

  void _syncZoomState() {
    final scale = _transformController.value.getMaxScaleOnAxis();
    final zoomed = scale > 1.02;
    if (!zoomed && scale != 1.0) {
      _transformController.value = Matrix4.identity();
    }
    if (zoomed != _isZoomed && mounted) {
      setState(() => _isZoomed = zoomed);
    }
  }

  void _handleDoubleTap() {
    if (_isZoomed) {
      _resetZoom();
      return;
    }
    const scale = 2.5;
    final pos = _doubleTapDown?.localPosition;
    final matrix = Matrix4.diagonal3Values(scale, scale, 1);
    if (pos != null) {
      matrix.setTranslationRaw(
        -pos.dx * (scale - 1),
        -pos.dy * (scale - 1),
        0,
      );
    }
    _transformController.value = matrix;
    setState(() => _isZoomed = true);
  }

  double _offsetForIndex(int index) {
    var offset = 0.0;
    for (var page = 0; page < index; page++) {
      offset += widget.controller.pageHeight(page, _layoutWidth);
    }
    return offset;
  }

  int _indexAtOffset(double offset) {
    var cursor = 0.0;
    for (var index = 0; index < widget.controller.pages.length; index++) {
      cursor += widget.controller.pageHeight(index, _layoutWidth);
      if (offset < cursor) return index;
    }
    return widget.controller.pages.isEmpty
        ? 0
        : widget.controller.pages.length - 1;
  }

  void _onScroll() {
    if (_adjustingScroll || !_scrollController.hasClients) return;
    final page = _indexAtOffset(_scrollController.offset + 1);
    _anchorPage = page;
    widget.controller.setCurrentPage(page);
  }

  void _jumpToIndex(int index) {
    if (!_scrollController.hasClients || widget.controller.pages.isEmpty) {
      return;
    }
    final clamped = index.clamp(0, widget.controller.pages.length - 1);
    _anchorPage = clamped;
    final position = _scrollController.position;
    final target = _offsetForIndex(clamped).clamp(0.0, position.maxScrollExtent);
    _adjustingScroll = true;
    _scrollController.jumpTo(target);
    _adjustingScroll = false;
  }

  void _scrollBy(double offset, Duration duration) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final target = (_scrollController.offset + offset).clamp(
      0.0,
      position.maxScrollExtent,
    );
    if (duration == Duration.zero) {
      _scrollController.jumpTo(target);
    } else {
      _scrollController.animateTo(
        target,
        duration: duration,
        curve: Curves.easeOut,
      );
    }
  }

  void _handleTap() {
    final details = _tapDown;
    if (details == null) return;
    final height = context.size?.height ?? MediaQuery.sizeOf(context).height;
    final conf = ReaderConf.instance;
    if (!conf.enableGesture || _isZoomed) {
      widget.reader.openOrCloseToolbar();
      return;
    }
    final edge = height * (1 - conf.verticalCenterFraction) / 2;
    if (details.localPosition.dy < edge) {
      widget.reader.pageTurnForVertical(-height * conf.slipFactor);
    } else if (details.localPosition.dy > height - edge) {
      widget.reader.pageTurnForVertical(height * conf.slipFactor);
    } else {
      widget.reader.openOrCloseToolbar();
    }
  }

  @override
  void dispose() {
    widget.reader.detachVerticalScrollActions(_scrollOwner);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _transformController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = widget.controller.pages;
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth =
            constraints.maxWidth.isFinite && constraints.maxWidth > 1
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        _layoutWidth = availableWidth * widget.widthRatio.clamp(0.05, 1.0);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => _tapDown = details,
          onTap: _handleTap,
          onDoubleTapDown: (details) => _doubleTapDown = details,
          onDoubleTap: _handleDoubleTap,
          child: InteractiveViewer(
            transformationController: _transformController,
            minScale: 1.0,
            maxScale: 3.5,
            panEnabled: _isZoomed,
            scaleEnabled: true,
            onInteractionEnd: (_) => _syncZoomState(),
            child: ColoredBox(
              color: context.semanticColors.readerCanvas,
              child: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: _layoutWidth,
                  child: ListView.builder(
                    controller: _scrollController,
                    physics: _isZoomed
                        ? const NeverScrollableScrollPhysics()
                        : widget.physics,
                    padding: EdgeInsets.zero,
                    scrollCacheExtent: ScrollCacheExtent.pixels(
                      MediaQuery.sizeOf(context).height * 2.0,
                    ),
                    itemCount: pages.length + 1,
                    itemBuilder: (context, index) {
                      if (index == pages.length) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 32),
                          child: Text(
                            '本章完',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: context
                                  .semanticColors
                                  .readerControlForeground
                                  .withValues(alpha: 0.54),
                            ),
                          ),
                        );
                      }
                      final height = widget.controller.pageHeight(
                        index,
                        _layoutWidth,
                      );
                      if (!widget.controller.shouldLoad(index)) {
                        return SizedBox(height: height);
                      }
                      final page = pages[index];
                      return ReaderV2PageImage(
                        key: ValueKey<String>(
                          '${widget.controller.session.traceId}|${page.cacheKey}',
                        ),
                        page: page,
                        session: widget.controller.session,
                        scheduler: widget.controller.scheduler,
                        priority: widget.controller.priorityFor(index),
                        bytesLoader: widget.controller.bytesLoader,
                        placeholderHeight: height,
                        fit: BoxFit.fitWidth,
                        onImageSize: (size) {
                          final oldHeight = widget.controller.pageHeight(
                            index,
                            _layoutWidth,
                          );
                          widget.controller.recordImageSize(page, size);
                          final newHeight = widget.controller.pageHeight(
                            index,
                            _layoutWidth,
                          );
                          final delta = newHeight - oldHeight;
                          if (!mounted) return;
                          setState(() {});
                          if (delta.abs() > 0.5 &&
                              index < _anchorPage &&
                              _scrollController.hasClients) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (!mounted || !_scrollController.hasClients) {
                                return;
                              }
                              final maxExtent =
                                  _scrollController.position.maxScrollExtent;
                              final nextOffset =
                                  (_scrollController.offset + delta).clamp(
                                    0.0,
                                    maxExtent,
                                  );
                              _adjustingScroll = true;
                              _scrollController.jumpTo(nextOffset);
                              _adjustingScroll = false;
                            });
                          }
                        },
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
