import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/domain_models.dart';

class NotificationResult {
  const NotificationResult({
    required this.ok,
    required this.statusMessage,
  });

  final bool ok;
  final String statusMessage;
}

/// Dispatches notifications to desktop, webhook, and Telegram Bot channels
/// (matching TalkBar's notification channels + Telegram test & delivery flow)
/// while honoring Private AI Mode firewall boundaries.
class NotificationDeliveryService {
  NotificationDeliveryService({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  Future<NotificationResult> send({
    required NotificationChannel channel,
    required String title,
    required String body,
    required bool privateAiMode,
  }) async {
    if (!channel.enabled) {
      return const NotificationResult(
        ok: false,
        statusMessage: 'Channel is disabled',
      );
    }

    switch (channel.kind) {
      case NotificationChannelKind.desktop:
        return _sendDesktop(title, body);
      case NotificationChannelKind.webhook:
        final parsed = Uri.tryParse(channel.endpointOrChatId.trim());
        if (parsed == null ||
            (parsed.scheme != 'http' && parsed.scheme != 'https') ||
            parsed.host.isEmpty) {
          return const NotificationResult(
            ok: false,
            statusMessage: 'Invalid webhook URL (must be http:// or https://)',
          );
        }
        if (privateAiMode && !_isLoopbackHost(parsed.host)) {
          return const NotificationResult(
            ok: false,
            statusMessage:
                'Blocked by Private AI Mode firewall (external webhook)',
          );
        }
        return _sendWebhook(channel, title, body);
      case NotificationChannelKind.telegramBot:
        if (privateAiMode) {
          return const NotificationResult(
            ok: false,
            statusMessage:
                'Blocked by Private AI Mode firewall (Telegram Bot API)',
          );
        }
        return _sendTelegram(channel, title, body);
    }
  }

  Future<NotificationResult> testChannel({
    required NotificationChannel channel,
    required bool privateAiMode,
  }) async {
    if (channel.kind == NotificationChannelKind.telegramBot) {
      if (privateAiMode) {
        return const NotificationResult(
          ok: false,
          statusMessage:
              'Blocked by Private AI Mode firewall (disable Private AI Mode to test Telegram Bot)',
        );
      }
      final token = channel.secretToken.trim();
      if (token.isEmpty) {
        return const NotificationResult(
          ok: false,
          statusMessage: 'Missing Telegram bot token',
        );
      }
      try {
        final resp = await _client
            .get(Uri.parse('https://api.telegram.org/bot$token/getMe'))
            .timeout(const Duration(seconds: 10));
        if (resp.statusCode == 200) {
          final json = jsonDecode(resp.body) as Map<String, dynamic>;
          final username = (json['result'] as Map?)?['username'] ?? 'bot';
          return NotificationResult(
            ok: true,
            statusMessage: 'Telegram Bot verified (@$username)',
          );
        }
        return NotificationResult(
          ok: false,
          statusMessage: 'Telegram getMe HTTP ${resp.statusCode}',
        );
      } catch (e) {
        return NotificationResult(
          ok: false,
          statusMessage: 'Telegram probe error: $e',
        );
      }
    }

    return send(
      channel: channel.copyWith(enabled: true),
      title: 'VoxBar Test Notification',
      body: 'Channel "${channel.name}" is connected and ready.',
      privateAiMode: privateAiMode,
    );
  }

  Future<NotificationResult> _sendDesktop(String title, String body) async {
    try {
      if (Platform.isLinux) {
        final which = await Process.run('which', ['notify-send'])
            .timeout(const Duration(seconds: 5));
        if (which.exitCode == 0) {
          await Process.run('notify-send', ['VoxBar: $title', body])
              .timeout(const Duration(seconds: 5));
          return const NotificationResult(
            ok: true,
            statusMessage: 'Sent desktop notification via notify-send',
          );
        }
      } else if (Platform.isMacOS) {
        String escAppleScript(String s) => s
            .replaceAll('\\', '\\\\')
            .replaceAll('"', '\\"')
            .replaceAll('\r', ' ')
            .replaceAll('\n', ' ');
        final safeTitle = escAppleScript(title);
        final safeBody = escAppleScript(body);
        await Process.run('osascript', [
          '-e',
          'display notification "$safeBody" with title "$safeTitle"',
        ]).timeout(const Duration(seconds: 5));
        return const NotificationResult(
          ok: true,
          statusMessage: 'Sent macOS desktop notification',
        );
      }
      return NotificationResult(
        ok: true,
        statusMessage: 'Recorded in-app desktop notification: $title',
      );
    } catch (e) {
      return NotificationResult(
        ok: true,
        statusMessage: 'Recorded in-app notification (OS notifier fallback: $e)',
      );
    }
  }

  Future<NotificationResult> _sendWebhook(
    NotificationChannel channel,
    String title,
    String body,
  ) async {
    final url = channel.endpointOrChatId.trim();
    if (url.isEmpty) {
      return const NotificationResult(
        ok: false,
        statusMessage: 'Webhook URL is empty',
      );
    }
    try {
      final resp = await _client
          .post(
            Uri.parse(url),
            headers: {
              'Content-Type': 'application/json',
              if (channel.secretToken.trim().isNotEmpty)
                'Authorization': channel.secretToken.trim(),
            },
            body: jsonEncode({
              'source': 'voxbar',
              'title': title,
              'text': '$title\n$body',
              'body': body,
              'timestamp': DateTime.now().toIso8601String(),
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return NotificationResult(
          ok: true,
          statusMessage: 'Webhook delivered (HTTP ${resp.statusCode})',
        );
      }
      return NotificationResult(
        ok: false,
        statusMessage: 'Webhook HTTP ${resp.statusCode}',
      );
    } catch (e) {
      return NotificationResult(
        ok: false,
        statusMessage: 'Webhook error: $e',
      );
    }
  }

  Future<NotificationResult> _sendTelegram(
    NotificationChannel channel,
    String title,
    String body,
  ) async {
    final token = channel.secretToken.trim();
    final chatId = channel.endpointOrChatId.trim();
    if (token.isEmpty || chatId.isEmpty) {
      return const NotificationResult(
        ok: false,
        statusMessage: 'Telegram Bot requires both bot token and chat ID',
      );
    }
    try {
      final escapedTitle = _escapeTelegramMarkdown(title);
      final escapedBody = _escapeTelegramMarkdown(body);
      final url = Uri.parse('https://api.telegram.org/bot$token/sendMessage');
      var resp = await _client
          .post(
            url,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'chat_id': chatId,
              'text': '*$escapedTitle*\n$escapedBody',
              'parse_mode': 'Markdown',
            }),
          )
          .timeout(const Duration(seconds: 12));
      // Fallback to plain text if Telegram rejects Markdown formatting with HTTP 400.
      if (resp.statusCode == 400) {
        resp = await _client
            .post(
              url,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'chat_id': chatId,
                'text': '$title\n$body',
              }),
            )
            .timeout(const Duration(seconds: 12));
      }
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return const NotificationResult(
          ok: true,
          statusMessage: 'Telegram message sent',
        );
      }
      return NotificationResult(
        ok: false,
        statusMessage: 'Telegram sendMessage HTTP ${resp.statusCode}',
      );
    } catch (e) {
      return NotificationResult(
        ok: false,
        statusMessage: 'Telegram send error: $e',
      );
    }
  }

  String _escapeTelegramMarkdown(String input) => input
      .replaceAll('\\', '\\\\')
      .replaceAll('_', '\\_')
      .replaceAll('*', '\\*')
      .replaceAll('[', '\\[')
      .replaceAll('`', '\\`');

  bool _isLoopbackHost(String host) {
    final h = host.toLowerCase();
    return h == '127.0.0.1' || h == 'localhost' || h == '::1';
  }

  void dispose() => _client.close();
}
