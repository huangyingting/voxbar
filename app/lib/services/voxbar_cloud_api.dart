import 'dart:convert';

import 'package:http/http.dart' as http;

import 'op_trace.dart';

/// A VoxBar Cloud request that the server refused.
class CloudApiException implements Exception {
  const CloudApiException(this.status, this.code, this.message);

  final int status;

  /// Server error code: `invalid_credentials`, `email_taken`,
  /// `weak_password`, `invalid_email`, `upgrade_required`,
  /// `quota_exceeded`, `rate_limited`, `unauthorized`, … or `network` when
  /// the server could not be reached.
  final String code;
  final String message;

  @override
  String toString() => message;
}

/// What VoxBar Cloud tells every app (`GET /v1/status`): a notice from
/// the operators, and the oldest app version it still serves.
class ServiceStatus {
  const ServiceStatus({
    this.noticeLevel = '',
    this.noticeEn = '',
    this.noticeZh = '',
    this.minAppVersion = '',
  });

  factory ServiceStatus.fromJson(Map<String, dynamic> json) {
    final notice = json['notice'] is Map ? json['notice'] as Map : const {};
    return ServiceStatus(
      noticeLevel: '${notice['level'] ?? ''}',
      noticeEn: '${notice['en'] ?? ''}',
      noticeZh: '${notice['zh'] ?? ''}',
      minAppVersion: '${json['min_app_version'] ?? ''}',
    );
  }

  static const none = ServiceStatus();

  /// `info` or `warning`.
  final String noticeLevel;
  final String noticeEn;
  final String noticeZh;
  final String minAppVersion;

  /// The notice in the UI's language (the other when only it is given).
  String notice({required bool zh}) {
    final first = zh ? noticeZh : noticeEn;
    return first.isNotEmpty ? first : (zh ? noticeEn : noticeZh);
  }
}

/// Access and refresh tokens from signing in.
class CloudTokens {
  const CloudTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
}

/// The signed-in account: plan, this month's usage and the features the
/// plan includes.
class CloudAccount {
  const CloudAccount({
    required this.id,
    required this.email,
    required this.plan,
    required this.tokensUsed,
    required this.tokensLimit,
    required this.features,
    this.billing = false,
    this.planExpiresAt,
  });

  final String id;
  final String email;
  final String plan;
  final int tokensUsed;
  final int tokensLimit;
  final Set<String> features;

  /// Whether upgrading is available.
  final bool billing;
  final DateTime? planExpiresAt;

  bool get isPro => plan != 'free';

  bool includes(String feature) => features.contains(feature);

  /// Share of this month's AI allowance used (0–1).
  double get usage =>
      tokensLimit <= 0 ? 0 : (tokensUsed / tokensLimit).clamp(0.0, 1.0);

  static CloudAccount fromJson(Map<String, dynamic> json) {
    final usage = (json['usage'] as Map?) ?? const {};
    return CloudAccount(
      id: '${json['id']}',
      email: '${json['email']}',
      plan: (json['plan'] as String?) ?? 'free',
      tokensUsed: (usage['tokens_used'] as num?)?.toInt() ?? 0,
      tokensLimit: (usage['tokens_limit'] as num?)?.toInt() ?? 0,
      features: {
        for (final f in (json['features'] as List?) ?? const [])
          if (f is Map && f['included'] == true) '${f['name']}',
      },
      billing: json['billing'] == true,
      planExpiresAt: DateTime.tryParse('${json['plan_expires_at']}'),
    );
  }
}

/// HTTP client for the VoxBar Cloud API (see `server/`).
class VoxbarCloudApi {
  VoxbarCloudApi({http.Client? client}) : _http = client ?? http.Client();

  final http.Client _http;

  /// The HTTP client (for requests made elsewhere, such as statistics).
  http.Client get client => _http;

  static const _timeout = Duration(seconds: 20);

  Future<Map<String, dynamic>> _send(
    String method,
    String baseUrl,
    String path, {
    Object? body,
    String? token,
  }) => OpTrace.run('cloud', '$method $path', (span) async {
    final uri = Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}$path');
    final req = http.Request(method, uri)
      ..headers['Content-Type'] = 'application/json'
      ..headers.addAll(span.cloudHeaders());
    if (token != null) req.headers['Authorization'] = 'Bearer $token';
    if (body != null) req.body = jsonEncode(body);
    final http.Response resp;
    try {
      resp = await http.Response.fromStream(
        await _http.send(req).timeout(_timeout),
      );
    } catch (_) {
      span.fail('network');
      throw const CloudApiException(
        0,
        'network',
        'VoxBar Cloud is not reachable. Check your connection.',
      );
    }
    span.attrs['status'] = resp.statusCode;
    Map<String, dynamic> json = const {};
    if (resp.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
        if (decoded is Map<String, dynamic>) json = decoded;
      } catch (_) {}
    }
    if (resp.statusCode >= 200 && resp.statusCode < 300) return json;
    final error = (json['error'] as Map?) ?? const {};
    final code = (error['code'] as String?) ?? 'http_${resp.statusCode}';
    span.fail(code);
    throw CloudApiException(
      resp.statusCode,
      code,
      (error['message'] as String?) ?? 'VoxBar Cloud returned an error.',
    );
  });

  CloudTokens _tokens(Map<String, dynamic> json) => CloudTokens(
    accessToken: '${json['access_token']}',
    refreshToken: '${json['refresh_token']}',
    expiresAt: DateTime.now().add(
      Duration(seconds: (json['expires_in'] as num?)?.toInt() ?? 3600),
    ),
  );

  Future<CloudTokens> signUp(String baseUrl, String email, String password) =>
      _send(
        'POST',
        baseUrl,
        '/v1/auth/signup',
        body: {'email': email, 'password': password},
      ).then(_tokens);

  Future<CloudTokens> signIn(String baseUrl, String email, String password) =>
      _send(
        'POST',
        baseUrl,
        '/v1/auth/login',
        body: {'email': email, 'password': password},
      ).then(_tokens);

  Future<CloudTokens> refresh(String baseUrl, String refreshToken) => _send(
    'POST',
    baseUrl,
    '/v1/auth/refresh',
    body: {'refresh_token': refreshToken},
  ).then(_tokens);

  Future<void> signOut(String baseUrl, String refreshToken) => _send(
    'POST',
    baseUrl,
    '/v1/auth/logout',
    body: {'refresh_token': refreshToken},
  );

  Future<CloudAccount> account(String baseUrl, String token) => _send(
    'GET',
    baseUrl,
    '/v1/account',
    token: token,
  ).then(CloudAccount.fromJson);

  Future<void> deleteAccount(String baseUrl, String token) =>
      _send('DELETE', baseUrl, '/v1/account', token: token);

  /// A Stripe Checkout page for upgrading to Pro.
  Future<String> checkoutUrl(String baseUrl, String token) => _send(
    'POST',
    baseUrl,
    '/v1/billing/checkout',
    token: token,
  ).then((json) => '${json['url']}');

  /// What VoxBar Cloud tells every app: a notice and the minimum version.
  Future<ServiceStatus> status(String baseUrl) =>
      _send('GET', baseUrl, '/v1/status').then(ServiceStatus.fromJson);

  /// Sends a problem report ([token] when signed in); its reference
  /// (`FB-1A2B3C4D`).
  Future<String> sendFeedback(
    String baseUrl, {
    String? token,
    required String message,
    String contact = '',
    String report = '',
  }) => _send(
    'POST',
    baseUrl,
    '/v1/feedback',
    token: token,
    body: {'message': message, 'contact': contact, 'report': report},
  ).then((json) => '${json['reference']}');

  /// The Stripe page for managing the subscription.
  Future<String> portalUrl(String baseUrl, String token) => _send(
    'POST',
    baseUrl,
    '/v1/billing/portal',
    token: token,
  ).then((json) => '${json['url']}');

  void dispose() => _http.close();
}
