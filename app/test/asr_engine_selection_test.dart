import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/device_benchmark_service.dart';

void main() {
  group('ASR engine selection', () {
    test('only the evaluated speech models and their runtimes ship', () {
      final asr = AppCatalogs.localModels.where(
        (m) => m.kind == LocalModelKind.asr,
      );
      expect(
        {for (final m in asr) m.id: m.runtimeEngine},
        {
          'cohere-transcribe-2-nano-q5_k': 'crispasr',
          'cohere-transcribe-2-q5_k': 'crispasr',
          'sensevoice-small-int8': 'onnx-asr',
          'gigaamV3': 'onnx-asr',
        },
      );
    });

    test('sherpa-onnx models are single-file SenseVoice/CTC exports', () {
      final onnx = AppCatalogs.localModels.where(
        (m) => m.kind == LocalModelKind.asr && m.runtimeEngine == 'onnx-asr',
      );
      for (final spec in onnx) {
        final names = spec.files.map((f) => f.fileName).toList();
        expect(names, contains('tokens.txt'), reason: spec.id);
        // voxbar_sherpa rejects multi-file (encoder/decoder/joiner) models.
        expect(
          names.where((n) => n.endsWith('.onnx')),
          hasLength(1),
          reason: spec.id,
        );
      }
    });

    test('models removed from the catalog fall back to the defaults', () {
      const defaults = WorkspaceSettings();
      final migrated = AppCatalogs.withKnownModels(
        const WorkspaceSettings(
          activeAsrModelId: 'whisperSmall',
          activeVadModelId: 'silero-vad-v5',
          operationProviderMap: {
            'summary': 'builtin-local',
            'groundedChat': 'ollama-local',
            'notesAi': 'openai-byok',
          },
        ),
      );
      expect(migrated.activeAsrModelId, defaults.activeAsrModelId);
      expect(migrated.activeVadModelId, defaults.activeVadModelId);
      // AI that ran on removed local runtimes moves to VoxBar Cloud.
      expect(migrated.operationProviderMap, {
        'summary': 'voxbar-cloud',
        'groundedChat': 'voxbar-cloud',
        'notesAi': 'openai-byok',
      });

      const kept = WorkspaceSettings(activeAsrModelId: 'sensevoice-small-int8');
      expect(
        AppCatalogs.withKnownModels(kept).activeAsrModelId,
        'sensevoice-small-int8',
      );
      expect(
        AppCatalogs.localModels.where(
          (m) => m.id.startsWith('whisper') || m.runtimeEngine == 'whisper.cpp',
        ),
        isEmpty,
      );
    });

    test('CrispASR and sherpa-onnx availability are tracked separately', () {
      const crispOnly = LocalEngineAvailability(
        onnxAsrReady: false,
        crispAsrReady: true,
      );
      expect(crispOnly.supportsEngine('crispasr'), isTrue);
      expect(crispOnly.supportsEngine('onnx-asr'), isFalse);
      expect(crispOnly.anyAsrReady, isTrue);
      const sherpaOnly = LocalEngineAvailability(
        onnxAsrReady: true,
        crispAsrReady: false,
      );
      expect(sherpaOnly.supportsEngine('crispasr'), isFalse);
      expect(sherpaOnly.supportsEngine('onnx-asr'), isTrue);
    });
  });
}
