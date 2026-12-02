import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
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
  });

  final CommunityAudioAttachment attachment;
  final Uint8List? bytes;
  final String? filename;
}

/// Threads-grade audio attachment player supporting both:
/// - [compact] inline feed pill (`▶ Title · Artist`, with expandable highlight card),
/// - full composer/expanded preview card with cover badge, playback controls, and
///   highlighted quote / lyrics lines.
class CommunityAudioAttachmentCard extends StatefulWidget {
  const CommunityAudioAttachmentCard({
    super.key,
    required this.audio,
    this.compact = true,
    this.localBytes,
    this.onRemove,
    this.onEdit,
    this.initiallyExpandedNote = false,
  });

  final CommunityAudioAttachment audio;
  final bool compact;
  final Uint8List? localBytes;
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
    final durationLabel = _isPlaying && _position > Duration.zero
        ? _formatDuration(_position)
        : widget.audio.formattedDuration;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Semantics(
          button: true,
          label:
              '${_isPlaying ? 'Pause' : 'Play'} audio ${widget.audio.title}${artist.isNotEmpty ? ' by $artist' : ''}',
          child: InkWell(
            borderRadius: context.radius(theme.radii.pill),
            hoverColor: Colors.transparent,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            onTap: _togglePlay,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  vertical: context.sp(theme.spacing.xxs),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    // Circular dark play/pause button (matches Threads pill)
                    AnimatedContainer(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : theme.motion.fast,
                      width: context.sz(34),
                      height: context.sz(34),
                      decoration: BoxDecoration(
                        color: _isPlaying
                            ? colors.primary
                            : colors.surfaceMuted,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _isPlaying
                              ? colors.primary
                              : colors.border.withValues(alpha: 0.8),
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
                            : Icon(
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
                    SizedBox(width: context.sp(theme.spacing.sm)),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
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
                                  ),
                                ),
                                if (artist.isNotEmpty) ...<InlineSpan>[
                                  TextSpan(
                                    text: ' · ',
                                    style: context.uiText.body.copyWith(
                                      color: colors.foregroundMuted,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  TextSpan(
                                    text: artist,
                                    style: context.uiText.body.copyWith(
                                      color: colors.foregroundMuted,
                                      fontSize: context.fs(13.5),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (_isPlaying || _progress > 0) ...<Widget>[
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: context.radius(theme.radii.pill),
                              child: LinearProgressIndicator(
                                value: _progress > 0 ? _progress : null,
                                minHeight: 2.5,
                                backgroundColor: colors.surfaceMuted,
                                color: colors.primary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (durationLabel.isNotEmpty) ...<Widget>[
                      SizedBox(width: context.sp(theme.spacing.xs)),
                      Text(
                        durationLabel,
                        style: context.uiText.caption.copyWith(
                          color: colors.foregroundSubtle,
                          fontSize: context.fs(11.5),
                        ),
                      ),
                    ],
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
        ),
        if (hasNote && _showLyricsCard) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.xs)),
          _buildHighlightLinesBlock(context, theme),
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
        color: colors.surfaceMuted.withValues(alpha: 0.45),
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
              _buildCoverBadge(context, theme, compact: showRichCard),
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
                backgroundColor: colors.surface,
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

  Widget _buildCoverBadge(
    BuildContext context,
    UiTheme theme, {
    required bool compact,
  }) {
    final colors = theme.colors;
    final double dim = context.sz(compact ? 44 : 60);
    final cover = widget.audio.coverUrl?.trim();

    return SizedBox(
      width: compact ? dim : dim + 10,
      height: dim,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: <Widget>[
          // Subtle vinyl disc peeking to the right in composer preview (Screenshot 9)
          if (!compact)
            Positioned(
              right: 0,
              child: Container(
                width: dim * 0.84,
                height: dim * 0.84,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.surface,
                  border: Border.all(
                    color: colors.border.withValues(alpha: 0.7),
                    width: theme.borders.hairline,
                  ),
                ),
                child: Center(
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.surfaceMuted,
                    ),
                  ),
                ),
              ),
            ),
          ClipRRect(
            borderRadius: context.radius(theme.radii.md),
            child: Container(
              width: dim,
              height: dim,
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.14),
                borderRadius: context.radius(theme.radii.md),
                border: Border.all(
                  color: colors.border.withValues(alpha: 0.7),
                  width: theme.borders.hairline,
                ),
              ),
              child: cover != null && cover.isNotEmpty
                  ? UiRemoteImage(
                      url: cover,
                      width: dim,
                      height: dim,
                      fit: BoxFit.cover,
                      semanticLabel: '${widget.audio.title} cover art',
                    )
                  : Center(
                      child: Icon(
                        Icons.graphic_eq_rounded,
                        size: context.sz(compact ? 22 : 26),
                        color: colors.primary,
                      ),
                    ),
            ),
          ),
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

/// Dialog allowing traders to attach an audio file (MP3, M4A, WAV, AAC, OGG, WebM
/// up to 20 MB) or audio URL with optional title, artist/label, and highlighted
/// transcript/lyrics lines.
Future<CommunityAudioPickResult?> showCommunityAudioAttachDialog(
  BuildContext context, {
  CommunityAudioAttachment? initialAudio,
  Uint8List? initialBytes,
  String? initialFilename,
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
  int? detectedDurationSeconds = initialAudio?.durationSeconds;
  String? compressionSavingsLabel;
  String? errorText;
  bool picking = false;

  final result = await UiDialog.show<CommunityAudioPickResult>(
    context,
    maxWidth: 540,
    child: StatefulBuilder(
      builder: (BuildContext ctx, StateSetter setDialogState) {
        final theme = ctx.ui;
        final colors = theme.colors;

        Future<void> pickAudioFile() async {
          if (picking) return;
          setDialogState(() {
            picking = true;
            errorText = null;
          });
          try {
            final res = await FilePicker.platform.pickFiles(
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
              withData: true,
            );
            if (res == null || res.files.isEmpty) {
              setDialogState(() => picking = false);
              return;
            }
            final file = res.files.first;
            final bytes = file.bytes;
            if (bytes == null || bytes.isEmpty) {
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
              detectedDurationSeconds =
                  compressed.durationSeconds ?? detectedDurationSeconds;
              compressionSavingsLabel = compressed.savingsRatio >= 0.05
                  ? 'compressed -${compressed.savingsPercent}'
                  : null;
              urlCtrl.clear();
              if (titleCtrl.text.trim().isEmpty && baseTitle.isNotEmpty) {
                titleCtrl.text = baseTitle;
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

        return UiDialog(
          title: initialAudio != null
              ? 'Edit Audio Attachment'
              : 'Attach Audio',
          description:
              'Add a voice market brief, trade debrief, or audio clip (MP3, M4A, WAV, AAC, OGG up to 20 MB).',
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                // File Picker Drop Zone
                Container(
                  padding: EdgeInsets.all(ctx.sp(theme.spacing.sm)),
                  decoration: BoxDecoration(
                    color: colors.surfaceMuted.withValues(alpha: 0.45),
                    borderRadius: ctx.radius(theme.radii.md),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: 0.14),
                          borderRadius: ctx.radius(theme.radii.md),
                        ),
                        child: Icon(
                          Icons.graphic_eq_rounded,
                          color: colors.primary,
                          size: 22,
                        ),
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
                                  : 'MP3, M4A, WAV, AAC, OGG · Max 20 MB',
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
                      coverUrl: initialAudio?.coverUrl,
                      durationSeconds: detectedDurationSeconds,
                      highlightText: resolvedHighlight,
                      lyrics: resolvedLyricsLines.isEmpty
                          ? null
                          : resolvedLyricsLines,
                    ),
                    bytes: pickedBytes,
                    filename: pickedFilename,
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
