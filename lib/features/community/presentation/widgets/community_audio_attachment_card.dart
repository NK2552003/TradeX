import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/core/utils/app_image_picker.dart';
import 'package:alphajournal/core/utils/attachment_compression_service.dart';
import 'package:alphajournal/features/community/models/community_models.dart';

/// Coordinates audio playback across the community feed so only one clip plays
/// at a time.
class _CommunityAudioCoordinator {
  static VoidCallback? _pauseCurrent;

  static void claim(VoidCallback pauseSelf) {
    if (_pauseCurrent != null && _pauseCurrent != pauseSelf) {
      try {
        _pauseCurrent!();
      } catch (_) {}
    }
    _pauseCurrent = pauseSelf;
  }

  static void release(VoidCallback pauseSelf) {
    if (_pauseCurrent == pauseSelf) {
      _pauseCurrent = null;
    }
  }
}

/// Result returned from [showCommunityAudioAttachDialog].
class CommunityAudioPickResult {
  const CommunityAudioPickResult({
    required this.attachment,
    this.bytes,
    this.filename,
    this.coverBytes,
    this.coverFilename,
  });

  final CommunityAudioAttachment attachment;
  final Uint8List? bytes;
  final String? filename;
  final Uint8List? coverBytes;
  final String? coverFilename;
}

/// Threads-grade audio attachment player supporting both:
/// - [compact] inline feed player with opaque album-art sleeve + animated vinyl
///   disc (20% tucked peek when idle, sliding out and spinning on play),
/// - full composer/expanded preview card with album art, spinning vinyl record,
///   playback controls, and highlighted quote / lyrics lines.
class CommunityAudioAttachmentCard extends StatefulWidget {
  const CommunityAudioAttachmentCard({
    super.key,
    required this.audio,
    this.compact = true,
    this.localBytes,
    this.localCoverBytes,
    this.onRemove,
    this.onEdit,
    this.initiallyExpandedNote = false,
  });

  final CommunityAudioAttachment audio;
  final bool compact;
  final Uint8List? localBytes;
  final Uint8List? localCoverBytes;
  final VoidCallback? onRemove;
  final VoidCallback? onEdit;
  final bool initiallyExpandedNote;

  @override
  State<CommunityAudioAttachmentCard> createState() =>
      _CommunityAudioAttachmentCardState();
}

class _CommunityAudioAttachmentCardState
    extends State<CommunityAudioAttachmentCard> {
  AudioPlayer? _player;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<void>? _completeSub;
  StreamSubscription<PlayerState>? _stateSub;

  bool _isPlaying = false;
  bool _isLoading = false;
  bool _showLyricsCard = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  @override
  void initState() {
    super.initState();
    _showLyricsCard =
        widget.initiallyExpandedNote ||
        (!widget.compact && widget.audio.hasExpandedNote);
  }

  @override
  void didUpdateWidget(covariant CommunityAudioAttachmentCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.audio.url != widget.audio.url ||
        oldWidget.localBytes != widget.localBytes) {
      unawaited(_stopAndReset());
    }
    if (!widget.compact &&
        !oldWidget.audio.hasExpandedNote &&
        widget.audio.hasExpandedNote) {
      _showLyricsCard = true;
    }
  }

  @override
  void dispose() {
    _CommunityAudioCoordinator.release(_pauseFromCoordinator);
    _posSub?.cancel();
    _durSub?.cancel();
    _completeSub?.cancel();
    _stateSub?.cancel();
    unawaited(_player?.dispose());
    super.dispose();
  }

  void _pauseFromCoordinator() {
    if (_isPlaying) {
      unawaited(_pause());
    }
  }

  AudioPlayer _ensurePlayer() {
    if (_player != null) return _player!;
    final player = AudioPlayer();
    _player = player;
    _posSub = player.onPositionChanged.listen((Duration pos) {
      if (!mounted) return;
      setState(() => _position = pos);
    });
    _durSub = player.onDurationChanged.listen((Duration dur) {
      if (!mounted) return;
      setState(() => _duration = dur);
    });
    _completeSub = player.onPlayerComplete.listen((_) {
      _CommunityAudioCoordinator.release(_pauseFromCoordinator);
      if (!mounted) return;
      setState(() {
        _isPlaying = false;
        _isLoading = false;
        _position = Duration.zero;
      });
    });
    _stateSub = player.onPlayerStateChanged.listen((PlayerState state) {
      if (!mounted) return;
      final playing = state == PlayerState.playing;
      if (_isPlaying != playing || (_isLoading && playing)) {
        setState(() {
          _isPlaying = playing;
          if (playing) _isLoading = false;
        });
      }
    });
    return player;
  }

  Future<void> _stopAndReset() async {
    _CommunityAudioCoordinator.release(_pauseFromCoordinator);
    try {
      await _player?.stop();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _isPlaying = false;
        _isLoading = false;
        _position = Duration.zero;
      });
    }
  }

  Future<void> _pause() async {
    _CommunityAudioCoordinator.release(_pauseFromCoordinator);
    try {
      await _player?.pause();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _isPlaying = false;
        _isLoading = false;
      });
    }
  }

  Future<void> _togglePlay() async {
    HapticFeedback.selectionClick();
    if (_isPlaying) {
      await _pause();
      return;
    }
    final bytes = widget.localBytes;
    final url = widget.audio.url.trim();
    if ((bytes == null || bytes.isEmpty) && url.isEmpty) {
      if (mounted) {
        UiToast.info(
          context,
          title: 'Audio unavailable',
          message: 'No audio source is attached to this clip yet.',
        );
      }
      return;
    }

    _CommunityAudioCoordinator.claim(_pauseFromCoordinator);
    if (mounted) {
      setState(() => _isLoading = true);
    }
    try {
      final player = _ensurePlayer();
      if (_position > Duration.zero &&
          _duration > Duration.zero &&
          _position < _duration) {
        await player.resume();
      } else if (bytes != null && bytes.isNotEmpty) {
        await player.play(BytesSource(bytes));
      } else {
        await player.play(UrlSource(url));
      }
      if (mounted) {
        setState(() {
          _isPlaying = true;
          _isLoading = false;
        });
      }
    } catch (error) {
      _CommunityAudioCoordinator.release(_pauseFromCoordinator);
      if (mounted) {
        setState(() {
          _isPlaying = false;
          _isLoading = false;
        });
        UiToast.warning(
          context,
          title: 'Playback unavailable',
          message: 'Could not play this audio clip on this device.',
        );
      }
      if (kDebugMode) {
        debugPrint('[CommunityAudioAttachmentCard] playback error: $error');
      }
    }
  }

  double get _progress {
    final totalMs = _duration.inMilliseconds > 0
        ? _duration.inMilliseconds
        : ((widget.audio.durationSeconds ?? 0) * 1000);
    if (totalMs <= 0) return 0;
    return (_position.inMilliseconds / totalMs).clamp(0.0, 1.0);
  }

  String _formatDuration(Duration d) {
    final total = d.inSeconds.clamp(0, 35999);
    final mins = total ~/ 60;
    final secs = total % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  String get _subtitleText {
    final artist = widget.audio.artist?.trim() ?? '';
    return artist;
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    if (widget.compact) {
      return _buildCompactPill(context, theme);
    }
    return _buildExpandedCard(context, theme);
  }

  Widget _buildCompactPill(BuildContext context, UiTheme theme) {
    final colors = theme.colors;
    final hasNote = widget.audio.hasExpandedNote;
    final artist = _subtitleText;
    final String totalDuration = _duration > Duration.zero
        ? _formatDuration(_duration)
        : widget.audio.formattedDuration;
    final String durationLabel = (_isPlaying || _progress > 0) &&
            _position > Duration.zero
        ? (totalDuration.isNotEmpty
              ? '${_formatDuration(_position)} / $totalDuration'
              : _formatDuration(_position))
        : totalDuration;
    final bool showProgress = _isPlaying || _progress > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Semantics(
          button: true,
          label:
              '${_isPlaying ? 'Pause' : 'Play'} audio ${widget.audio.title}${artist.isNotEmpty ? ' by $artist' : ''}',
          child: InkWell(
            borderRadius: context.radius(theme.radii.md),
            hoverColor: Colors.transparent,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            onTap: _togglePlay,
            child: Padding(
              padding: EdgeInsets.symmetric(
                vertical: context.sp(theme.spacing.xs),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.max,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  // Opaque album-art sleeve + animated spinning vinyl disc
                  CommunityVinylAlbumArt(
                    isPlaying: _isPlaying,
                    progress: _progress,
                    showProgress: showProgress,
                    coverUrl: widget.audio.coverUrl,
                    coverBytes: widget.localCoverBytes,
                    size: context.sz(44),
                    semanticLabel: '${widget.audio.title} album artwork',
                  ),
                  SizedBox(width: context.sp(theme.spacing.sm) + 4),
                  Expanded(
                    child: Column(
                      key: const ValueKey<String>('audio-meta-column'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text.rich(
                          TextSpan(
                            children: <InlineSpan>[
                              TextSpan(
                                text: widget.audio.title,
                                style: context.uiText.body.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: colors.foreground,
                                  fontSize: context.fs(13.5),
                                  height: 1.2,
                                ),
                              ),
                              if (artist.isNotEmpty) ...<InlineSpan>[
                                TextSpan(
                                  text: ' · ',
                                  style: context.uiText.body.copyWith(
                                    color: colors.foregroundMuted,
                                    fontWeight: FontWeight.w600,
                                    fontSize: context.fs(13.5),
                                    height: 1.2,
                                  ),
                                ),
                                TextSpan(
                                  text: artist,
                                  style: context.uiText.body.copyWith(
                                    color: colors.foregroundMuted,
                                    fontSize: context.fs(13.5),
                                    height: 1.2,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textHeightBehavior: const TextHeightBehavior(
                            applyHeightToFirstAscent: false,
                            applyHeightToLastDescent: false,
                          ),
                        ),
                        if (durationLabel.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 3),
                          Text(
                            durationLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textHeightBehavior: const TextHeightBehavior(
                              applyHeightToFirstAscent: false,
                              applyHeightToLastDescent: false,
                            ),
                            style: context.uiText.caption.copyWith(
                              color: colors.foregroundSubtle,
                              fontSize: context.fs(11.5),
                              height: 1.15,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  SizedBox(width: context.sp(theme.spacing.md)),
                  // Circular play/pause control optically aligned with the cover & metadata
                  SizedBox(
                    key: const ValueKey<String>('audio-play-toggle'),
                    width: context.sz(36),
                    height: context.sz(36),
                    child: Stack(
                      alignment: Alignment.center,
                      children: <Widget>[
                        if (showProgress && !_isLoading)
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _AudioButtonProgressRingPainter(
                                progress: _progress,
                                trackColor: colors.border.withValues(
                                  alpha: 0.45,
                                ),
                                activeColor: colors.primary,
                              ),
                            ),
                          ),
                        AnimatedContainer(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : theme.motion.fast,
                          width: context.sz(32),
                          height: context.sz(32),
                          decoration: BoxDecoration(
                            color: _isPlaying
                                ? colors.primary
                                : colors.surfaceMuted,
                            shape: BoxShape.circle,
                            border: showProgress
                                ? null
                                : Border.all(
                                    color: colors.border.withValues(
                                      alpha: 0.8,
                                    ),
                                    width: theme.borders.hairline,
                                  ),
                          ),
                          child: Center(
                            child: _isLoading
                                ? SizedBox(
                                    width: context.sz(14),
                                    height: context.sz(14),
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: _isPlaying
                                          ? colors.onPrimary
                                          : colors.foreground,
                                    ),
                                  )
                                : Padding(
                                    padding: EdgeInsets.only(
                                      left: _isPlaying ? 0 : 1.5,
                                    ),
                                    child: Icon(
                                      _isPlaying
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      size: context.sz(18),
                                      color: _isPlaying
                                          ? colors.onPrimary
                                          : colors.foreground,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hasNote) ...<Widget>[
                    SizedBox(width: context.sp(theme.spacing.xxs)),
                    UiIconButton(
                      icon: _showLyricsCard
                          ? Icons.expand_less_rounded
                          : Icons.notes_rounded,
                      size: UiSize.xs,
                      tooltip: _showLyricsCard
                          ? 'Hide highlighted notes'
                          : 'Show highlighted notes',
                      onPressed: () => setState(
                        () => _showLyricsCard = !_showLyricsCard,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (hasNote && _showLyricsCard) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.xs)),
          SizedBox(
            width: double.infinity,
            child: _buildHighlightLinesBlock(context, theme),
          ),
        ],
      ],
    );
  }

  Widget _buildExpandedCard(BuildContext context, UiTheme theme) {
    final colors = theme.colors;
    final hasNote = widget.audio.hasExpandedNote;
    final showRichCard = hasNote && _showLyricsCard;
    final artist = _subtitleText;
    final durationLabel = _isPlaying && _position > Duration.zero
        ? _formatDuration(_position)
        : widget.audio.formattedDuration;

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: context.radius(theme.radii.lg),
        border: Border.all(
          color: colors.border.withValues(alpha: 0.85),
          width: theme.borders.hairline,
        ),
      ),
      padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              InkWell(
                onTap: _togglePlay,
                borderRadius: context.radius(theme.radii.md),
                hoverColor: Colors.transparent,
                splashColor: Colors.transparent,
                highlightColor: Colors.transparent,
                child: CommunityVinylAlbumArt(
                  isPlaying: _isPlaying,
                  progress: _progress,
                  showProgress: _isPlaying || _progress > 0,
                  coverUrl: widget.audio.coverUrl,
                  coverBytes: widget.localCoverBytes,
                  size: context.sz(showRichCard ? 52 : 64),
                  semanticLabel: '${widget.audio.title} album artwork',
                ),
              ),
              SizedBox(width: context.sp(theme.spacing.sm)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      widget.audio.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.uiText.bodyStrong.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                    if (artist.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.uiText.caption.copyWith(
                          color: colors.foregroundMuted,
                        ),
                      ),
                    ],
                    if (durationLabel.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        durationLabel,
                        style: context.uiText.caption.copyWith(
                          color: colors.foregroundSubtle,
                          fontSize: context.fs(11),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: context.sp(theme.spacing.xs)),
              if (hasNote)
                UiIconButton(
                  icon: _showLyricsCard
                      ? Icons.view_agenda_outlined
                      : Icons.subtitles_outlined,
                  size: UiSize.sm,
                  tooltip: _showLyricsCard
                      ? 'Compact audio card'
                      : 'Show highlighted lines',
                  onPressed: () =>
                      setState(() => _showLyricsCard = !_showLyricsCard),
                ),
              if (widget.onEdit != null)
                UiIconButton(
                  icon: Icons.edit_outlined,
                  size: UiSize.sm,
                  tooltip: 'Edit audio details',
                  onPressed: widget.onEdit,
                ),
              UiIconButton(
                icon: _isPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
                size: UiSize.sm,
                variant: _isPlaying ? UiVariant.primary : UiVariant.soft,
                tooltip: _isPlaying ? 'Pause audio' : 'Play audio preview',
                onPressed: _togglePlay,
              ),
              if (widget.onRemove != null)
                UiIconButton(
                  icon: Icons.close_rounded,
                  size: UiSize.sm,
                  tooltip: 'Remove audio',
                  onPressed: widget.onRemove,
                ),
            ],
          ),
          if (_isPlaying || _progress > 0) ...<Widget>[
            SizedBox(height: context.sp(theme.spacing.xs)),
            ClipRRect(
              borderRadius: context.radius(theme.radii.pill),
              child: LinearProgressIndicator(
                value: _progress > 0 ? _progress : null,
                minHeight: 3,
                backgroundColor: colors.surfaceMuted,
                color: colors.primary,
              ),
            ),
          ],
          if (showRichCard) ...<Widget>[
            SizedBox(height: context.sp(theme.spacing.sm)),
            _buildHighlightLinesBlock(context, theme),
          ],
        ],
      ),
    );
  }

  Widget _buildHighlightLinesBlock(BuildContext context, UiTheme theme) {
    final colors = theme.colors;
    final highlight = widget.audio.highlightText?.trim();
    final extraLines = (widget.audio.lyrics ?? const <String>[])
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .take(4)
        .toList();

    return Container(
      padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: context.radius(theme.radii.md),
        border: Border.all(
          color: colors.border.withValues(alpha: 0.7),
          width: theme.borders.hairline,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (highlight != null && highlight.isNotEmpty)
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: context.sp(theme.spacing.xs),
                vertical: context.sp(theme.spacing.xxs),
              ),
              decoration: BoxDecoration(
                color: colors.warning.withValues(alpha: 0.22),
                borderRadius: context.radius(theme.radii.sm),
              ),
              child: Text(
                highlight,
                style: context.uiText.bodyStrong.copyWith(
                  color: colors.warning,
                  fontWeight: FontWeight.w700,
                  height: 1.35,
                ),
              ),
            ),
          for (int i = 0; i < extraLines.length; i++) ...<Widget>[
            SizedBox(
              height: context.sp(
                i == 0 && highlight != null && highlight.isNotEmpty
                    ? theme.spacing.xs
                    : theme.spacing.xxs,
              ),
            ),
            Text(
              extraLines[i],
              style: context.uiText.body.copyWith(
                color: colors.foregroundMuted,
                height: 1.38,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Opaque album-art sleeve with a realistic vinyl record tucked 20% behind it
/// when idle/paused and smoothly sliding out + rotating continuously while
/// [isPlaying] is `true`.
class CommunityVinylAlbumArt extends StatefulWidget {
  const CommunityVinylAlbumArt({
    super.key,
    required this.isPlaying,
    required this.size,
    this.progress = 0.0,
    this.showProgress = false,
    this.coverUrl,
    this.coverBytes,
    this.semanticLabel,
  });

  final bool isPlaying;
  final double size;

  /// Normalized playback progress (`0.0` to `1.0`) rendered along the exposed
  /// outer rim of the vinyl disc when playing or paused mid-track.
  final double progress;

  /// Whether the playback progress arc should be painted on the vinyl disc.
  final bool showProgress;
  final String? coverUrl;
  final Uint8List? coverBytes;
  final String? semanticLabel;

  /// Exposed fraction of the vinyl disc peeking out to the right when paused.
  static const double closedPeekFraction = 0.20;

  /// Exposed fraction of the vinyl disc slid out to the right when playing.
  static const double openPeekFraction = 0.42;

  @override
  State<CommunityVinylAlbumArt> createState() => _CommunityVinylAlbumArtState();
}

class _CommunityVinylAlbumArtState extends State<CommunityVinylAlbumArt>
    with TickerProviderStateMixin {
  late final AnimationController _slideController;
  late final Animation<double> _slideAnimation;
  late final AnimationController _spinController;
  Uint8List? _decodedDataUriBytes;
  String? _decodedDataUriSource;

  @override
  void initState() {
    super.initState();
    _slideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 220),
      value: widget.isPlaying ? 1.0 : 0.0,
    );
    _slideAnimation = CurvedAnimation(
      parent: _slideController,
      curve: const Cubic(0.18, 1.08, 0.32, 1.0),
      reverseCurve: Curves.easeOutCubic,
    );
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4200),
    );
    _syncDecodedDataUri();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (widget.isPlaying) {
      if (reduceMotion) {
        _slideController.value = 1.0;
        _spinController.stop(canceled: false);
      } else if (!_spinController.isAnimating) {
        _spinController.repeat();
      }
    }
  }

  @override
  void didUpdateWidget(covariant CommunityVinylAlbumArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coverUrl != widget.coverUrl) {
      _syncDecodedDataUri();
    }
    if (oldWidget.isPlaying != widget.isPlaying) {
      final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
      if (widget.isPlaying) {
        if (reduceMotion) {
          _slideController.value = 1.0;
        } else {
          _slideController.forward();
          _spinController.repeat();
        }
      } else {
        // Hold current rotation angle when pausing instead of snapping to 0.
        _spinController.stop(canceled: false);
        if (reduceMotion) {
          _slideController.value = 0.0;
        } else {
          _slideController.reverse();
        }
      }
    }
  }

  void _syncDecodedDataUri() {
    final String url = widget.coverUrl?.trim() ?? '';
    if (url == _decodedDataUriSource) return;
    _decodedDataUriSource = url;
    _decodedDataUriBytes = null;
    if (url.startsWith('data:')) {
      final int comma = url.indexOf(',');
      if (comma > 0 && comma + 1 < url.length) {
        try {
          _decodedDataUriBytes = base64Decode(url.substring(comma + 1));
        } catch (_) {}
      }
    }
  }

  @override
  void dispose() {
    _slideController.dispose();
    _spinController.dispose();
    super.dispose();
  }

  Uint8List? get _effectiveMemoryBytes =>
      (widget.coverBytes != null && widget.coverBytes!.isNotEmpty)
          ? widget.coverBytes
          : _decodedDataUriBytes;

  String? get _effectiveRemoteUrl {
    if (_effectiveMemoryBytes != null) return null;
    final String url = widget.coverUrl?.trim() ?? '';
    if (url.isEmpty || url.startsWith('data:')) return null;
    return url;
  }

  Widget _buildArtworkFill(
    BuildContext context, {
    required double dim,
    required bool isDark,
    required UiColors colors,
    required bool isCenterLabel,
  }) {
    final Uint8List? memBytes = _effectiveMemoryBytes;
    final String? remoteUrl = _effectiveRemoteUrl;

    if (memBytes != null) {
      return Image.memory(
        memBytes,
        width: dim,
        height: dim,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _buildOpaqueFallbackArt(
          isDark: isDark,
          colors: colors,
          dim: dim,
          isCenterLabel: isCenterLabel,
        ),
      );
    }

    if (remoteUrl != null) {
      return Stack(
        fit: StackFit.expand,
        children: <Widget>[
          _buildOpaqueFallbackArt(
            isDark: isDark,
            colors: colors,
            dim: dim,
            isCenterLabel: isCenterLabel,
          ),
          UiRemoteImage(
            url: remoteUrl,
            width: dim,
            height: dim,
            fit: BoxFit.cover,
            semanticLabel: isCenterLabel ? null : widget.semanticLabel,
          ),
        ],
      );
    }

    return _buildOpaqueFallbackArt(
      isDark: isDark,
      colors: colors,
      dim: dim,
      isCenterLabel: isCenterLabel,
    );
  }

  Widget _buildOpaqueFallbackArt({
    required bool isDark,
    required UiColors colors,
    required double dim,
    required bool isCenterLabel,
  }) {
    if (isCenterLabel) {
      return DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              colors.primary,
              Color.lerp(colors.primary, const Color(0xFF0E1015), 0.45)!,
            ],
          ),
        ),
        child: Align(
          alignment: const Alignment(0.55, -0.35),
          child: Container(
            width: (dim * 0.16).clamp(2.5, 5.0),
            height: (dim * 0.16).clamp(2.5, 5.0),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.78),
            ),
          ),
        ),
      );
    }

    // 100% OPAQUE studio sleeve fallback so the vinyl disc behind NEVER bleeds through.
    final List<Color> sleeveGradient = isDark
        ? const <Color>[Color(0xFF25272F), Color(0xFF14151A)]
        : const <Color>[Color(0xFFEAECF2), Color(0xFFD6DAE4)];

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: sleeveGradient,
        ),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          Container(
            width: dim * 0.66,
            height: dim * 0.66,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: colors.foreground.withValues(alpha: isDark ? 0.08 : 0.1),
                width: 1,
              ),
            ),
          ),
          Icon(
            Icons.album_rounded,
            size: dim * 0.46,
            color: colors.foreground.withValues(alpha: isDark ? 0.84 : 0.78),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final double sleeveSize = widget.size;
    final double discSize = sleeveSize * 0.90;
    final double labelSize = discSize * 0.38;
    final double spindleSize = (discSize * 0.11).clamp(5.0, 9.0);
    final double sleeveRadius = (sleeveSize * 0.18).clamp(8.0, 14.0);
    final double peekClosed =
        discSize * CommunityVinylAlbumArt.closedPeekFraction;
    final double peekOpen = discSize * CommunityVinylAlbumArt.openPeekFraction;

    final Widget spinningRecord = RotationTransition(
      turns: _spinController,
      child: SizedBox(
        width: discSize,
        height: discSize,
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            CustomPaint(
              size: Size.square(discSize),
              painter: _VinylDiscPainter(isDark: isDark),
            ),
            // Mini album-art center record label rotating with the disc
            ClipOval(
              child: Container(
                width: labelSize,
                height: labelSize,
                color: const Color(0xFF15161B),
                child: _buildArtworkFill(
                  context,
                  dim: labelSize,
                  isDark: isDark,
                  colors: colors,
                  isCenterLabel: true,
                ),
              ),
            ),
            // Subtle label border ring
            IgnorePointer(
              child: Container(
                width: labelSize,
                height: labelSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.black.withValues(alpha: 0.45),
                    width: 1,
                  ),
                ),
              ),
            ),
            // Center spindle hole
            Container(
              width: spindleSize,
              height: spindleSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDark
                    ? const Color(0xFF0A0A0C)
                    : const Color(0xFF1F2127),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.25),
                  width: 0.8,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final Widget opaqueSleeve = DecoratedBox(
      key: const ValueKey<String>('audio-album-sleeve'),
      decoration: BoxDecoration(
        // Strictly opaque base color prevents any vinyl bleed-through.
        color: isDark ? const Color(0xFF18191E) : const Color(0xFFE8EAF0),
        borderRadius: BorderRadius.circular(sleeveRadius),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.62 : 0.24),
            blurRadius: 8,
            spreadRadius: -1,
            offset: const Offset(3, 1),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          ClipRRect(
            borderRadius: BorderRadius.circular(sleeveRadius),
            child: _buildArtworkFill(
              context,
              dim: sleeveSize,
              isDark: isDark,
              colors: colors,
              isCenterLabel: false,
            ),
          ),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(sleeveRadius),
                border: Border.all(
                  color: colors.border.withValues(alpha: 0.72),
                  width: theme.borders.hairline,
                ),
              ),
            ),
          ),
        ],
      ),
    );

    // Pre-build both layers inside RepaintBoundaries so GPU compositing spins
    // and slides cached textures at 120fps with zero widget or canvas repaints.
    final Widget vinylDiscLayer = RepaintBoundary(
      child: DecoratedBox(
        key: const ValueKey<String>('audio-vinyl-disc'),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.5 : 0.22),
              blurRadius: 7,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            RepaintBoundary(child: spinningRecord),
            // Stationary specular light reflection over spinning grooves
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: SweepGradient(
                    colors: <Color>[
                      Colors.transparent,
                      Colors.white.withValues(alpha: 0.13),
                      Colors.transparent,
                      Colors.transparent,
                      Colors.white.withValues(alpha: 0.08),
                      Colors.transparent,
                    ],
                    stops: const <double>[0.0, 0.14, 0.28, 0.52, 0.65, 0.82],
                  ),
                ),
              ),
            ),
            // Stationary playback progress gauge along the exposed outer vinyl rim
            if (widget.showProgress || widget.isPlaying || widget.progress > 0)
              IgnorePointer(
                child: CustomPaint(
                  key: const ValueKey<String>('audio-vinyl-progress'),
                  size: Size.square(discSize),
                  painter: _VinylProgressArcPainter(
                    progress: widget.progress.clamp(0.0, 1.0),
                    isPlaying: widget.isPlaying,
                    trackColor: Colors.white.withValues(alpha: 0.28),
                    activeColor: isDark
                        ? colors.primary
                        : const Color(0xFFFFFFFF),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    final Widget sleeveLayer = RepaintBoundary(child: opaqueSleeve);

    return AnimatedBuilder(
      animation: _slideAnimation,
      builder: (BuildContext ctx, Widget? _) {
        final double rawPeek =
            peekClosed + (peekOpen - peekClosed) * _slideAnimation.value;
        final double peek = rawPeek.clamp(0.0, discSize * 0.72);
        final double totalWidth = sleeveSize + peek;
        final double discLeft = sleeveSize + peek - discSize;

        return SizedBox(
          width: totalWidth,
          height: sleeveSize,
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              // Back layer: realistic vinyl disc sliding out & rotating
              Positioned(
                left: discLeft,
                top: (sleeveSize - discSize) / 2,
                width: discSize,
                height: discSize,
                child: vinylDiscLayer,
              ),
              // Front layer: 100% opaque album art sleeve
              Positioned(
                left: 0,
                top: 0,
                width: sleeveSize,
                height: sleeveSize,
                child: sleeveLayer,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _VinylDiscPainter extends CustomPainter {
  const _VinylDiscPainter({required this.isDark});

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2);
    final double radius = size.width / 2;

    // Matte-gloss deep vinyl disc surface
    final Paint bodyPaint = Paint()
      ..shader = RadialGradient(
        colors: isDark
            ? const <Color>[
                Color(0xFF1F2128),
                Color(0xFF121317),
                Color(0xFF1B1D23),
                Color(0xFF0D0E11),
              ]
            : const <Color>[
                Color(0xFF2B2E36),
                Color(0xFF191B20),
                Color(0xFF23262E),
                Color(0xFF13151A),
              ],
        stops: const <double>[0.0, 0.45, 0.78, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, bodyPaint);

    // Fine concentric vinyl micro-grooves
    final Paint groovePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.65;
    for (int i = 0; i < 5; i++) {
      final double frac = 0.48 + (i * 0.105);
      groovePaint.color = Colors.white.withValues(
        alpha: i.isEven ? 0.10 : 0.055,
      );
      canvas.drawCircle(center, radius * frac, groovePaint);
    }

    // Subtle rotating groove highlight arcs so spin motion reads crisply
    final Paint arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.16);
    final Rect grooveArcRect = Rect.fromCircle(
      center: center,
      radius: radius * 0.74,
    );
    canvas.drawArc(grooveArcRect, -0.45, 0.75, false, arcPaint);
    canvas.drawArc(grooveArcRect, math.pi - 0.45, 0.75, false, arcPaint);

    // Crisp outer rim highlight
    final Paint rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = Colors.white.withValues(alpha: 0.18);
    canvas.drawCircle(center, radius - 0.45, rimPaint);
  }

  @override
  bool shouldRepaint(covariant _VinylDiscPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}

/// Paints a crisp playback progress arc along the visible right outer rim of
/// the peeking vinyl disc so 0%–100% progress remains unobstructed by the
/// opaque album-art sleeve.
class _VinylProgressArcPainter extends CustomPainter {
  const _VinylProgressArcPainter({
    required this.progress,
    required this.isPlaying,
    required this.trackColor,
    required this.activeColor,
  });

  final double progress;
  final bool isPlaying;
  final Color trackColor;
  final Color activeColor;

  static const double _startAngle = -math.pi * 0.44;
  static const double _totalSweep = math.pi * 0.88;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2);
    final double strokeWidth = (size.width * 0.055).clamp(2.0, 3.0);
    final double radius = (size.width / 2) - strokeWidth * 0.65;
    final Rect arcRect = Rect.fromCircle(center: center, radius: radius);

    // Subtle dark backing channel for crisp edge contrast
    final Paint channelPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth + 1.2
      ..strokeCap = StrokeCap.round
      ..color = Colors.black.withValues(alpha: 0.52);
    canvas.drawArc(arcRect, _startAngle, _totalSweep, false, channelPaint);

    // Exposed track rail
    final Paint trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = trackColor;
    canvas.drawArc(arcRect, _startAngle, _totalSweep, false, trackPaint);

    final double clamped = progress.clamp(0.0, 1.0);
    final double effectiveSweep = clamped > 0
        ? math.max(_totalSweep * clamped, _totalSweep * 0.05)
        : (isPlaying ? _totalSweep * 0.05 : 0.0);
    if (effectiveSweep <= 0) return;

    final Paint activePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = activeColor;
    canvas.drawArc(arcRect, _startAngle, effectiveSweep, false, activePaint);
  }

  @override
  bool shouldRepaint(covariant _VinylProgressArcPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.isPlaying != isPlaying ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.activeColor != activeColor;
}

class _AudioButtonProgressRingPainter extends CustomPainter {
  const _AudioButtonProgressRingPainter({
    required this.progress,
    required this.trackColor,
    required this.activeColor,
  });

  final double progress;
  final Color trackColor;
  final Color activeColor;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2);
    const double strokeWidth = 2.0;
    final double radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final Rect rect = Rect.fromCircle(center: center, radius: radius);

    final Paint trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = trackColor;
    canvas.drawCircle(center, radius, trackPaint);

    final double clamped = progress.clamp(0.0, 1.0);
    if (clamped <= 0) return;
    final Paint activePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = activeColor;
    canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * clamped, false, activePaint);
  }

  @override
  bool shouldRepaint(covariant _AudioButtonProgressRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.activeColor != activeColor;
}

/// Dialog allowing traders to attach an audio file (MP3, M4A, WAV, AAC, OGG, WebM
/// up to 20 MB) or audio URL with automatic album-art extraction, optional custom
/// album art, title, artist/label, and highlighted transcript/lyrics lines.
Future<CommunityAudioPickResult?> showCommunityAudioAttachDialog(
  BuildContext context, {
  CommunityAudioAttachment? initialAudio,
  Uint8List? initialBytes,
  String? initialFilename,
  Uint8List? initialCoverBytes,
  String? initialCoverFilename,
  String defaultArtist = '',
}) async {
  const int maxAudioBytes = 20 * 1024 * 1024;
  final titleCtrl = TextEditingController(text: initialAudio?.title ?? '');
  final artistCtrl = TextEditingController(
    text: initialAudio?.artist?.trim().isNotEmpty == true
        ? initialAudio!.artist!
        : defaultArtist,
  );
  final highlightCtrl = TextEditingController(
    text: initialAudio?.highlightText ?? '',
  );
  final lyricsCtrl = TextEditingController(
    text: initialAudio?.lyrics?.join('\n') ?? '',
  );
  final urlCtrl = TextEditingController(
    text: initialBytes == null ? (initialAudio?.url ?? '') : '',
  );

  Uint8List? pickedBytes = initialBytes;
  String? pickedFilename = initialFilename;
  Uint8List? pickedCoverBytes = initialCoverBytes;
  String? pickedCoverFilename = initialCoverFilename;
  String? existingCoverUrl = initialAudio?.coverUrl;
  int? detectedDurationSeconds = initialAudio?.durationSeconds;
  String? compressionSavingsLabel;
  String? errorText;
  bool picking = false;
  bool pickingCover = false;

  final result = await UiDialog.show<CommunityAudioPickResult>(
    context,
    maxWidth: 540,
    child: StatefulBuilder(
      builder: (BuildContext ctx, StateSetter setDialogState) {
        final theme = ctx.ui;
        final colors = theme.colors;

        Future<void> pickCoverImage() async {
          if (pickingCover) return;
          setDialogState(() {
            pickingCover = true;
            errorText = null;
          });
          await Future<void>.delayed(Duration.zero);
          try {
            final AppPickedImage? picked = await AppImagePicker.pickSingleImage(
              maxBytes: 10 * 1024 * 1024,
              maxDimension: AttachmentCompressionService.avatarMaxDimension
                  .toDouble(),
            );
            if (!ctx.mounted) return;
            if (picked == null) {
              setDialogState(() => pickingCover = false);
              return;
            }
            Uint8List finalBytes = picked.bytes;
            String finalFilename = picked.filename;
            try {
              final optimized =
                  await AttachmentCompressionService.compressAttachment(
                    bytes: picked.bytes,
                    filename: picked.filename,
                    mimeType: picked.mimeType,
                    maxSizeBytes: 60 * 1024,
                    maxDimension: AttachmentCompressionService.avatarMaxDimension,
                  );
              finalBytes = optimized.bytes;
              finalFilename = optimized.filename;
            } catch (_) {
              // Keep original validated image bytes if WebP optimization fails.
            }
            if (!ctx.mounted) return;
            setDialogState(() {
              pickedCoverBytes = finalBytes;
              pickedCoverFilename = finalFilename;
              existingCoverUrl = null;
              pickingCover = false;
            });
          } catch (error) {
            if (!ctx.mounted) return;
            final String message = error is FormatException
                ? error.message
                : '$error';
            setDialogState(() {
              pickingCover = false;
              errorText = 'Could not prepare album artwork: $message';
            });
          }
        }

        Future<void> pickAudioFile() async {
          if (picking) return;
          setDialogState(() {
            picking = true;
            errorText = null;
          });
          await Future<void>.delayed(Duration.zero);
          try {
            final PlatformFile? file = await FilePicker.pickFile(
              type: FileType.custom,
              allowedExtensions: const <String>[
                'mp3',
                'm4a',
                'wav',
                'aac',
                'ogg',
                'webm',
                'flac',
              ],
            );
            if (file == null) {
              if (ctx.mounted) setDialogState(() => picking = false);
              return;
            }
            final int preSize = file.lengthSync() ?? await file.length() ?? 0;
            if (preSize > maxAudioBytes) {
              if (ctx.mounted) {
                setDialogState(() {
                  picking = false;
                  errorText = 'Audio attachment exceeds the 20 MB limit.';
                });
              }
              return;
            }
            final bytes = await file.readAsBytes();
            if (!ctx.mounted) return;
            if (bytes.isEmpty) {
              setDialogState(() {
                picking = false;
                errorText =
                    'Could not read audio bytes from the selected file.';
              });
              return;
            }
            if (bytes.length > maxAudioBytes) {
              setDialogState(() {
                picking = false;
                errorText = 'Audio attachment exceeds the 20 MB limit.';
              });
              return;
            }
            final compressed = await AttachmentCompressionService.compressAudio(
              bytes: bytes,
              filename: file.name,
            );
            final baseTitle = file.name
                .replaceFirst(RegExp(r'\.[^.]+$'), '')
                .replaceAll(RegExp(r'[_-]+'), ' ')
                .trim();
            setDialogState(() {
              pickedBytes = compressed.bytes;
              pickedFilename = compressed.filename;
              if (compressed.coverArtBytes != null &&
                  compressed.coverArtBytes!.isNotEmpty) {
                pickedCoverBytes = compressed.coverArtBytes;
                pickedCoverFilename = 'audio_cover.webp';
                existingCoverUrl = null;
              }
              detectedDurationSeconds =
                  compressed.durationSeconds ?? detectedDurationSeconds;
              compressionSavingsLabel = compressed.savingsRatio >= 0.05
                  ? 'compressed -${compressed.savingsPercent}'
                  : null;
              urlCtrl.clear();
              final String preferredTitle =
                  (compressed.detectedTitle != null &&
                      compressed.detectedTitle!.trim().isNotEmpty)
                  ? compressed.detectedTitle!.trim()
                  : baseTitle;
              if (titleCtrl.text.trim().isEmpty && preferredTitle.isNotEmpty) {
                titleCtrl.text = preferredTitle;
              }
              if (compressed.detectedArtist != null &&
                  compressed.detectedArtist!.trim().isNotEmpty &&
                  (artistCtrl.text.trim().isEmpty ||
                      artistCtrl.text.trim() == defaultArtist.trim())) {
                artistCtrl.text = compressed.detectedArtist!.trim();
              }
              picking = false;
              errorText = null;
            });
          } catch (error) {
            setDialogState(() {
              picking = false;
              errorText = 'Could not prepare audio file: $error';
            });
          }
        }

        final String sizeLabel = pickedBytes != null
            ? '${(pickedBytes!.length / (1024 * 1024)).toStringAsFixed(2)} MB${compressionSavingsLabel != null ? ' · $compressionSavingsLabel' : ''}'
            : '';
        final bool hasCoverArt =
            (pickedCoverBytes != null && pickedCoverBytes!.isNotEmpty) ||
            (existingCoverUrl != null && existingCoverUrl!.trim().isNotEmpty);

        return UiDialog(
          title: initialAudio != null
              ? 'Edit Audio Attachment'
              : 'Attach Audio',
          description:
              'Add a voice market brief, trade debrief, or audio clip (MP3, M4A, WAV, AAC, OGG, FLAC up to 20 MB). Embedded album art is extracted automatically.',
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                // File Picker + Album Art Preview Drop Zone
                Container(
                  padding: EdgeInsets.all(ctx.sp(theme.spacing.sm)),
                  decoration: BoxDecoration(
                    color: colors.surfaceMuted.withValues(alpha: 0.45),
                    borderRadius: ctx.radius(theme.radii.md),
                    border: Border.all(color: colors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          CommunityVinylAlbumArt(
                            isPlaying: false,
                            size: ctx.sz(48),
                            coverBytes: pickedCoverBytes,
                            coverUrl: existingCoverUrl,
                            semanticLabel: 'Audio album artwork preview',
                          ),
                          SizedBox(width: ctx.sp(theme.spacing.sm)),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  pickedFilename ?? 'Choose an audio file',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: ctx.uiText.bodyStrong.copyWith(
                                    fontSize: ctx.fs(13),
                                  ),
                                ),
                                Text(
                                  pickedBytes != null
                                      ? 'Ready to upload · $sizeLabel'
                                      : 'MP3, M4A, WAV, AAC, OGG, FLAC · Max 20 MB',
                                  style: ctx.uiText.caption.copyWith(
                                    color: colors.foregroundMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(width: ctx.sp(theme.spacing.xs)),
                          UiButton(
                            label: pickedBytes != null ? 'Replace' : 'Browse',
                            size: UiSize.sm,
                            variant: UiVariant.soft,
                            loading: picking,
                            onPressed: pickAudioFile,
                          ),
                        ],
                      ),
                      SizedBox(height: ctx.sp(theme.spacing.xs)),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              hasCoverArt
                                  ? 'Album art ready'
                                  : 'No embedded album art found',
                              style: ctx.uiText.caption.copyWith(
                                color: colors.foregroundMuted,
                              ),
                            ),
                          ),
                          UiButton(
                            label: hasCoverArt ? 'Change cover' : 'Add cover',
                            size: UiSize.xs,
                            variant: UiVariant.ghost,
                            icon: Icons.image_outlined,
                            loading: pickingCover,
                            onPressed: pickCoverImage,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                SizedBox(height: ctx.sp(theme.spacing.sm)),

                UiInput(
                  controller: titleCtrl,
                  label: 'Title',
                  hintText: 'e.g. Morning NIFTY Briefing, Opening Bell Note',
                  leadingIcon: Icons.music_note_rounded,
                ),
                SizedBox(height: ctx.sp(theme.spacing.sm)),
                UiInput(
                  controller: artistCtrl,
                  label: 'Speaker / Artist (optional)',
                  hintText: 'e.g. Trader handle or desk name',
                  leadingIcon: Icons.person_outline_rounded,
                ),
                SizedBox(height: ctx.sp(theme.spacing.sm)),
                UiInput(
                  controller: highlightCtrl,
                  label: 'Highlighted key line / quote (optional)',
                  hintText: 'Key takeaway highlighted on the audio card',
                  leadingIcon: Icons.format_quote_rounded,
                ),
                SizedBox(height: ctx.sp(theme.spacing.sm)),
                UiTextarea(
                  controller: lyricsCtrl,
                  label: 'Additional transcript / notes (optional)',
                  hintText: 'Optional lines shown beneath the highlighted quote',
                  rows: 2,
                  maxRows: 4,
                  showCounter: false,
                ),

                if (pickedBytes == null) ...<Widget>[
                  SizedBox(height: ctx.sp(theme.spacing.sm)),
                  UiInput(
                    controller: urlCtrl,
                    label: 'Or direct HTTPS audio URL',
                    hintText: 'https://.../clip.mp3',
                    leadingIcon: Icons.link_rounded,
                  ),
                ],

                if (errorText != null) ...<Widget>[
                  SizedBox(height: ctx.sp(theme.spacing.sm)),
                  UiCallout(
                    title: 'Audio attachment',
                    message: errorText!,
                    intent: UiIntent.warning,
                  ),
                ],
              ],
            ),
          ),
          actions: <Widget>[
            UiButton(
              label: 'Cancel',
              variant: UiVariant.ghost,
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            UiButton(
              label: initialAudio != null ? 'Save Audio' : 'Attach Audio',
              onPressed: () {
                final rawUrl = urlCtrl.text.trim();
                final existingUrl = initialAudio?.url.trim() ?? '';
                if (pickedBytes == null &&
                    rawUrl.isEmpty &&
                    existingUrl.isEmpty) {
                  setDialogState(() {
                    errorText =
                        'Select an audio file or enter a direct https:// audio URL.';
                  });
                  return;
                }
                if (pickedBytes == null && rawUrl.isNotEmpty) {
                  final parsed = Uri.tryParse(rawUrl);
                  if (parsed == null ||
                      !const <String>['https', 'http'].contains(parsed.scheme) ||
                      parsed.host.isEmpty) {
                    setDialogState(() {
                      errorText =
                          'Enter a valid audio URL starting with https://.';
                    });
                    return;
                  }
                }
                final resolvedTitle = titleCtrl.text.trim().isNotEmpty
                    ? titleCtrl.text.trim()
                    : (pickedFilename?.replaceFirst(RegExp(r'\.[^.]+$'), '') ??
                        'Audio clip');
                final resolvedArtist = artistCtrl.text.trim().isEmpty
                    ? null
                    : artistCtrl.text.trim();
                final resolvedHighlight = highlightCtrl.text.trim().isEmpty
                    ? null
                    : highlightCtrl.text.trim();
                final resolvedLyricsLines = lyricsCtrl.text
                    .split('\n')
                    .map((line) => line.trim())
                    .where((line) => line.isNotEmpty)
                    .toList(growable: false);

                Navigator.of(ctx).pop(
                  CommunityAudioPickResult(
                    attachment: CommunityAudioAttachment(
                      url: pickedBytes != null
                          ? (existingUrl.isNotEmpty
                              ? existingUrl
                              : 'pending://audio')
                          : (rawUrl.isNotEmpty ? rawUrl : existingUrl),
                      title: resolvedTitle,
                      artist: resolvedArtist,
                      coverUrl: existingCoverUrl,
                      durationSeconds: detectedDurationSeconds,
                      highlightText: resolvedHighlight,
                      lyrics: resolvedLyricsLines.isEmpty
                          ? null
                          : resolvedLyricsLines,
                    ),
                    bytes: pickedBytes,
                    filename: pickedFilename,
                    coverBytes: pickedCoverBytes,
                    coverFilename: pickedCoverFilename,
                  ),
                );
              },
            ),
          ],
        );
      },
    ),
  );

  titleCtrl.dispose();
  artistCtrl.dispose();
  highlightCtrl.dispose();
  lyricsCtrl.dispose();
  urlCtrl.dispose();
  return result;
}
