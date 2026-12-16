import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Where VoxBar's legal documents live (docs/legal in the repository).
class LegalLinks {
  static const _base =
      'https://github.com/huangyingting/voxbar/blob/main/docs/legal';

  static Uri privacy({bool zh = false}) =>
      Uri.parse('$_base/privacy${zh ? '.zh-CN' : ''}.md');

  static Uri terms({bool zh = false}) =>
      Uri.parse('$_base/terms${zh ? '.zh-CN' : ''}.md');
}

enum NoticeKind { library, model, font }

/// A third-party component VoxBar ships or downloads, and its licence.
/// THIRD_PARTY_NOTICES.md at the repository root lists the same entries
/// (a test keeps the two, and the model catalog, in step).
class ThirdPartyNotice {
  const ThirdPartyNotice({
    required this.name,
    required this.kind,
    required this.license,
    required this.source,
    required this.licenseAsset,
    this.attribution = '',
    this.modelIds = const [],
  });

  final String name;
  final NoticeKind kind;

  /// SPDX id or the licence's name, as shown next to a model.
  final String license;
  final String source;

  /// The full licence text, bundled with the app.
  final String licenseAsset;

  /// A notice the licence asks to be kept with the component.
  final String attribution;

  /// The speech catalog entries ([LocalModelSpec.id]) it covers.
  final List<String> modelIds;
}

class ThirdPartyNotices {
  static const _apache = 'assets/licenses/apache-2.0.txt';
  static const _nvidia = 'assets/licenses/nvidia-open-model-license.txt';
  static const _nvidiaNotice =
      'Licensed by NVIDIA Corporation under the NVIDIA Open Model License.';

  static const all = [
    // Native libraries in every build.
    ThirdPartyNotice(
      name: 'sherpa-onnx',
      kind: NoticeKind.library,
      license: 'Apache-2.0',
      source: 'https://github.com/k2-fsa/sherpa-onnx',
      licenseAsset: _apache,
      attribution:
          'Copyright (c) Xiaomi Corporation and the k2-fsa authors. Includes '
          'kaldi-native-fbank and other k2-fsa components (Apache-2.0).',
    ),
    ThirdPartyNotice(
      name: 'ONNX Runtime',
      kind: NoticeKind.library,
      license: 'MIT',
      source: 'https://github.com/microsoft/onnxruntime',
      licenseAsset: 'assets/licenses/onnxruntime.txt',
    ),
    ThirdPartyNotice(
      name: 'CrispASR',
      kind: NoticeKind.library,
      license: 'MIT',
      source: 'https://github.com/CrispStrobe/CrispASR',
      licenseAsset: 'assets/licenses/crispasr.txt',
    ),
    ThirdPartyNotice(
      name: 'ggml',
      kind: NoticeKind.library,
      license: 'MIT',
      source: 'https://github.com/ggml-org/ggml',
      licenseAsset: 'assets/licenses/ggml.txt',
    ),
    ThirdPartyNotice(
      name: 'SpeexDSP',
      kind: NoticeKind.library,
      license: 'BSD-3-Clause',
      source: 'https://github.com/xiph/speexdsp',
      licenseAsset: 'assets/licenses/speexdsp.txt',
    ),
    // Speech models: Silero VAD ships with the app, the rest download.
    ThirdPartyNotice(
      name: 'Silero VAD',
      kind: NoticeKind.model,
      license: 'MIT',
      source: 'https://github.com/snakers4/silero-vad',
      licenseAsset: 'assets/models/SILERO_VAD_LICENSE',
      modelIds: ['silero-vad'],
    ),
    ThirdPartyNotice(
      name: 'SenseVoice Small',
      kind: NoticeKind.model,
      license: 'FunASR Model License 1.1',
      source: 'https://github.com/FunAudioLLM/SenseVoice',
      licenseAsset: 'assets/licenses/funasr-model-license.txt',
      attribution:
          'SenseVoice Small by Alibaba Group (FunASR / FunAudioLLM); ONNX '
          'export by the sherpa-onnx project, weights quantized to INT8 by '
          'VoxBar.',
      modelIds: ['sensevoice-small-int8'],
    ),
    ThirdPartyNotice(
      name: 'Cohere Transcribe 2.0',
      kind: NoticeKind.model,
      license: 'Apache-2.0',
      source: 'https://huggingface.co/CohereLabs/cohere-transcribe-2.0',
      licenseAsset: _apache,
      attribution:
          'Cohere Transcribe 2.0 and 2.0 Nano by Cohere Labs; GGUF '
          'conversion by cstr.',
      modelIds: ['cohere-transcribe-2-nano-q5_k', 'cohere-transcribe-2-q5_k'],
    ),
    ThirdPartyNotice(
      name: 'GigaAM v3',
      kind: NoticeKind.model,
      license: 'MIT',
      source: 'https://github.com/salute-developers/GigaAM',
      licenseAsset: 'assets/licenses/gigaam.txt',
      attribution:
          'GigaAM by SberDevices (salute-developers); ONNX export by the '
          'sherpa-onnx project.',
      modelIds: ['gigaamV3'],
    ),
    ThirdPartyNotice(
      name: 'WeSpeaker ResNet34-LM',
      kind: NoticeKind.model,
      license: 'Apache-2.0',
      source: 'https://github.com/wenet-e2e/wespeaker',
      licenseAsset: _apache,
      attribution: 'WeSpeaker by the WeNet community, trained on VoxCeleb.',
      modelIds: ['wespeaker-voxceleb-resnet34-LM'],
    ),
    ThirdPartyNotice(
      name: 'Streaming Sortformer 4-speaker v2.1',
      kind: NoticeKind.model,
      license: 'NVIDIA Open Model License',
      source:
          'https://huggingface.co/nvidia/diar_streaming_sortformer_4spk-v2.1',
      licenseAsset: _nvidia,
      attribution:
          '$_nvidiaNotice ONNX export, weights quantized to INT8 by VoxBar.',
      modelIds: ['sortformer-4spk'],
    ),
    ThirdPartyNotice(
      name: 'Ultra Sortformer 8-speaker v1',
      kind: NoticeKind.model,
      license: 'NVIDIA Open Model License',
      source: 'https://huggingface.co/mago-ai/ultra_diar_streaming_sortformer_8spk_v1',
      licenseAsset: _nvidia,
      attribution:
          '$_nvidiaNotice Derived from NVIDIA Streaming Sortformer by the '
          'Ultra-Sortformer project; ONNX export, weights quantized to INT8 '
          'by VoxBar.',
      modelIds: ['ultra-sortformer-8spk'],
    ),
    ThirdPartyNotice(
      name: 'Nemotron 3 Diarization',
      kind: NoticeKind.model,
      license: 'OpenMDW-1.1',
      source: 'https://huggingface.co/nvidia/Nemotron-3-Diarization',
      licenseAsset: 'assets/licenses/openmdw-1.1.txt',
      attribution: 'Nemotron 3 Diarization by NVIDIA; INT8 ONNX export.',
      modelIds: ['nemotron3-diarization'],
    ),
    ThirdPartyNotice(
      name: 'DPDFNet',
      kind: NoticeKind.model,
      license: 'Apache-2.0',
      source: 'https://huggingface.co/Ceva-IP/DPDFNet',
      licenseAsset: _apache,
      attribution: 'DPDFNet by Ceva.',
      modelIds: ['dpdfnet-baseline'],
    ),
    // Fonts.
    ThirdPartyNotice(
      name: 'Inter',
      kind: NoticeKind.font,
      license: 'OFL-1.1',
      source: 'https://github.com/rsms/inter',
      licenseAsset: 'assets/fonts/LICENSE-Inter-OFL.txt',
    ),
    ThirdPartyNotice(
      name: 'Noto Sans SC',
      kind: NoticeKind.font,
      license: 'OFL-1.1',
      source: 'https://github.com/notofonts/noto-cjk',
      licenseAsset: 'assets/fonts/LICENSE-NotoSansCJK-OFL.txt',
    ),
    ThirdPartyNotice(
      name: 'JetBrains Mono',
      kind: NoticeKind.font,
      license: 'OFL-1.1',
      source: 'https://github.com/JetBrains/JetBrainsMono',
      licenseAsset: 'assets/fonts/LICENSE-JetBrainsMono-OFL.txt',
    ),
  ];

  /// The notice covering speech model [modelId], if any.
  static ThirdPartyNotice? forModel(String modelId) {
    for (final n in all) {
      if (n.modelIds.contains(modelId)) return n;
    }
    return null;
  }

  /// Adds every entry to the app's license page (next to the Dart
  /// packages Flutter registers itself).
  static void register([AssetBundle? bundle]) {
    LicenseRegistry.addLicense(() async* {
      final assets = bundle ?? rootBundle;
      for (final n in all) {
        final text = await assets.loadString(n.licenseAsset);
        yield LicenseEntryWithLineBreaks(
          [n.name],
          [
            if (n.attribution.isNotEmpty) n.attribution,
            n.source,
            text,
          ].join('\n\n'),
        );
      }
    });
  }
}
