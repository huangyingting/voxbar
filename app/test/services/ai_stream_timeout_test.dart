import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';

void main() {
  test(
    'an answer whose connection goes quiet ends instead of hanging',
    () async {
      final body = StreamController<List<int>>();
      addTearDown(body.close);
      final client = MockClient.streaming((request, _) async {
        // One piece of the answer, then nothing more.
        body.add(
          utf8.encode(
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': 'Friday'},
                },
              ],
            })}\n\n',
          ),
        );
        return http.StreamedResponse(body.stream, 200);
      });
      final router = AiRouterService(
        httpClient: client,
        streamIdleTimeout: const Duration(milliseconds: 300),
      );
      final pieces = await router
          .streamChatCompletion(
            provider: const AiProviderProfile(
              id: 'p',
              name: 'Model',
              type: AiProviderType.openAiCompatible,
              baseUrl: 'https://api.example.com/v1',
              modelId: 'm',
              apiKey: 'k',
              isLocal: false,
            ),
            privateMode: false,
            trustedLocalHosts: const [],
            systemPrompt: 's',
            userPrompt: 'u',
          )
          .toList()
          .timeout(const Duration(seconds: 5));
      // What arrived is kept.
      expect(pieces, ['Friday']);
    },
  );
}
