import 'dart:convert';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/data/owned_record_writer.dart';
import 'package:alphajournal/features/community/models/community_models.dart';

/// Creates a private draft, writes its children, then publishes or schedules
/// the complete post with structured columns (falling back gracefully when
/// targeting an older database schema).
class CommunityPostWriter {
  CommunityPostWriter(this.client, this.actorId);
  final SupabaseClient client;
  final String actorId;

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  Future<void> create(CommunityPost post) async {
    if (actorId.isEmpty) throw StateError('Sign in to publish a post.');
    var inserted = false;
    try {
      final String? cleanTopic = post.topic?.trim();
      final bool isScheduled =
          post.scheduledFor != null &&
          post.scheduledFor!.isAfter(DateTime.now());
      final String? quotedId =
          post.quoted != null && _uuidPattern.hasMatch(post.quoted!.id)
          ? post.quoted!.id
          : null;
      final String? quotedDiscussionId =
          post.quotedDiscussionId != null &&
              _uuidPattern.hasMatch(post.quotedDiscussionId!)
          ? post.quotedDiscussionId
          : (post.quotedDiscussion != null &&
                    _uuidPattern.hasMatch(post.quotedDiscussion!.id)
                ? post.quotedDiscussion!.id
                : null);
      final String? quotedDiscussionReplyId =
          post.quotedDiscussionReplyId != null &&
              _uuidPattern.hasMatch(post.quotedDiscussionReplyId!)
          ? post.quotedDiscussionReplyId
          : (post.quotedDiscussion?.quotedReplyId != null &&
                    _uuidPattern.hasMatch(post.quotedDiscussion!.quotedReplyId!)
                ? post.quotedDiscussion!.quotedReplyId
                : null);
      final String? cleanVideo = post.videoUrl?.trim().isNotEmpty == true
          ? post.videoUrl!.trim()
          : null;
      final String? cleanWarning =
          post.contentWarning?.trim().isNotEmpty == true
          ? post.contentWarning!.trim()
          : null;

      final Map<String, dynamic> richRow = <String, dynamic>{
        'id': post.id,
        'author_id': actorId,
        'body': post.body,
        'title': post.tickers.isEmpty ? 'Post' : post.tickers.first,
        'kind': post.poll != null
            ? 'poll'
            : post.tradeSetup != null
            ? 'signal'
            : 'standard',
        'tickers': post.tickers,
        'tags': post.tags,
        if (cleanTopic != null && cleanTopic.isNotEmpty) 'topic': cleanTopic,
        if (post.sentiment != null) 'sentiment': post.sentiment!.name,
        'video_url': ?cleanVideo,
        'quoted_post_id': ?quotedId,
        'quoted_discussion_id': ?quotedDiscussionId,
        'quoted_discussion_reply_id': ?quotedDiscussionReplyId,
        if (post.linkPreview != null) 'link_preview': post.linkPreview!.toJson(),
        'content_warning': ?cleanWarning,
        'is_nfa_disclosed': post.isNfaDisclosed,
        if (post.threadRootId != null &&
            _uuidPattern.hasMatch(post.threadRootId!))
          'thread_root_id': post.threadRootId,
        'thread_position': post.threadPosition,
        'reply_audience': post.replyAudience.name,
        'publish_status': isScheduled ? 'scheduled' : 'draft',
        if (isScheduled) 'scheduled_for': post.scheduledFor!.toUtc().toIso8601String(),
        'is_public': false,
        'visibility': 'private',
        'moderation_status': 'approved',
      };

      bool usedRichSchema = true;
      try {
        await client
            .from('community_posts')
            .insert(richRow)
            .select('id')
            .single();
      } catch (_) {
        usedRichSchema = false;
        // Fallback for pre-migration schemas that lack the structured columns.
        if (isScheduled) {
          throw StateError(
            'Scheduled publishing requires the latest backend migration. Your draft has been kept.',
          );
        }
        if (post.replyAudience != CommunityReplyAudience.everyone) {
          throw StateError(
            'Restricted replies require the latest backend migration. Your draft has been kept.',
          );
        }
        final StringBuffer legacyBody = StringBuffer(post.body);
        if (cleanVideo != null) {
          legacyBody.write('\n\nVideo: $cleanVideo');
        }
        if (post.quoted != null) {
          legacyBody.write(
            '\n\nQuoted post: /community?post=${Uri.encodeQueryComponent(post.quoted!.id)}',
          );
        }
        final Map<String, dynamic> legacyRow = <String, dynamic>{
          'id': post.id,
          'author_id': actorId,
          'body': legacyBody.toString(),
          'title': post.tickers.isEmpty ? 'Post' : post.tickers.first,
          'kind': richRow['kind'],
          'tickers': post.tickers,
          'tags': post.tags,
          if (cleanTopic != null && cleanTopic.isNotEmpty) 'topic': cleanTopic,
          'is_public': false,
          'visibility': 'private',
          'moderation_status': 'approved',
        };
        try {
          await client
              .from('community_posts')
              .insert(legacyRow)
              .select('id')
              .single();
        } catch (_) {
          final fallbackRow = Map<String, dynamic>.of(legacyRow)
            ..remove('topic');
          await client
              .from('community_posts')
              .insert(fallbackRow)
              .select('id')
              .single();
        }
      }
      inserted = true;
      await writeChildren(post);

      if (!isScheduled) {
        final Map<String, dynamic> publishPatch = <String, dynamic>{
          'is_public': post.isPublic,
          'visibility': post.isPublic ? 'public' : 'private',
          if (usedRichSchema) 'publish_status': 'published',
        };
        await OwnedRecordWriter(
          client: client,
          actorId: actorId,
        ).update(
          'community_posts',
          post.id,
          publishPatch,
          ownerColumn: 'author_id',
        );
      }
    } catch (_) {
      if (inserted) {
        try {
          await OwnedRecordWriter(
            client: client,
            actorId: actorId,
          ).delete('community_posts', post.id, ownerColumn: 'author_id');
        } catch (_) {
          /* Retained draft stays private. */
        }
      }
      rethrow;
    }
  }

  static Map<String, dynamic> candleAttachment(
    String postId,
    CommunityTradeSetup setup,
  ) => {
    'post_id': postId,
    'kind': 'chart_candles',
    'ref_id': setup.ticker,
    'title': setup.candlesFromImage
        ? 'Image-derived candles (approximate)'
        : 'Candlestick Chart Data',
    'url': jsonEncode([
      for (final candle in setup.candles)
        {
          'time': candle.time.toIso8601String(),
          'open': candle.open,
          'high': candle.high,
          'low': candle.low,
          'close': candle.close,
          'volume': candle.volume,
        },
    ]),
  };

  Future<void> writeChildren(CommunityPost post) async {
    final setup = post.tradeSetup;
    if (setup != null) {
      final entry = double.tryParse(setup.entry);
      final stop = double.tryParse(setup.stopLoss ?? '');
      final target = double.tryParse(setup.target ?? '');
      if (entry == null ||
          !entry.isFinite ||
          entry <= 0 ||
          stop == null ||
          !stop.isFinite ||
          stop <= 0 ||
          target == null ||
          !target.isFinite ||
          target <= 0) {
        throw StateError('Enter positive entry, stop-loss and target prices.');
      }
      final Map<String, dynamic> setupPayload = <String, dynamic>{
        'post_id': post.id,
        'ticker': setup.ticker,
        'side': setup.side.toLowerCase(),
        'entry': entry,
        'stop_loss': stop,
        'target1': target,
        if (setup.exit != null && double.tryParse(setup.exit!) != null)
          'exit_price': double.parse(setup.exit!),
        if (setup.instrumentType != null &&
            setup.instrumentType!.trim().isNotEmpty)
          'instrument_type': setup.instrumentType!.trim(),
        if (setup.catalyst != null && setup.catalyst!.trim().isNotEmpty)
          'catalyst': setup.catalyst!.trim(),
        if (setup.timeframe != null && setup.timeframe!.trim().isNotEmpty)
          'timeframe': setup.timeframe!.trim(),
        if (setup.rMultiple != null && setup.rMultiple!.trim().isNotEmpty)
          'r_multiple': setup.rMultiple!.trim(),
      };
      try {
        await client
            .from('community_post_trade_setups')
            .upsert(setupPayload, onConflict: 'post_id');
      } catch (_) {
        await client.from('community_post_trade_setups').upsert({
          'post_id': post.id,
          'ticker': setup.ticker,
          'side': setup.side.toLowerCase(),
          'entry': entry,
          'stop_loss': stop,
          'target1': target,
        }, onConflict: 'post_id');
      }
    }
    final List<Map<String, dynamic>> attachmentRows = <Map<String, dynamic>>[
      if (setup != null && setup.candles.isNotEmpty)
        candleAttachment(post.id, setup),
      for (int i = 0; i < post.effectiveImageUrls.length; i++)
        {
          'post_id': post.id,
          'kind': 'image',
          'ref_id': post.effectiveImageUrls[i],
          'url': post.effectiveImageUrls[i],
          'title': 'Chart image',
          'sort_order': i,
        },
      if (post.audioAttachment != null &&
          post.audioAttachment!.url.trim().isNotEmpty)
        {
          'post_id': post.id,
          'kind': 'audio',
          'url': post.audioAttachment!.url.trim(),
          'title': post.audioAttachment!.title.trim(),
          'ref_id': jsonEncode(post.audioAttachment!.toJson()),
        },
      if (post.attachment != null)
        {
          'post_id': post.id,
          'kind': post.attachment!.source.kind.name,
          'ref_id': post.attachment!.source.id,
          'title': post.attachment!.source.title,
        },
    ];
    if (attachmentRows.isNotEmpty) {
      try {
        await client.from('community_post_attachments').insert(attachmentRows);
      } catch (_) {
        await client.from('community_post_attachments').insert([
          for (final row in attachmentRows)
            Map<String, dynamic>.of(row)..remove('sort_order'),
        ]);
      }
    }
    final poll = post.poll;
    if (poll != null) {
      final Map<String, dynamic> pollRow = <String, dynamic>{
        if (_uuidPattern.hasMatch(poll.id)) 'id': poll.id,
        'post_id': post.id,
        'question': poll.question,
        'expires_at': poll.expiresAt?.toIso8601String(),
        'allow_multiple': poll.allowMultiple,
      };
      Map<String, dynamic> saved;
      try {
        saved = await client
            .from('community_polls')
            .insert(pollRow)
            .select('id')
            .single();
      } catch (_) {
        saved = await client
            .from('community_polls')
            .insert(Map<String, dynamic>.of(pollRow)..remove('allow_multiple'))
            .select('id')
            .single();
      }
      final pollId = saved['id'] ?? poll.id;
      await client.from('community_poll_options').insert([
        for (final option in poll.options)
          {
            if (_uuidPattern.hasMatch(option.id)) 'id': option.id,
            'poll_id': pollId,
            'option_text': option.text,
          },
      ]);
    }
  }
}
