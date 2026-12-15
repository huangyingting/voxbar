# Third-party notices

VoxBar includes, or downloads on request, the third-party components below. Each is used under the license named here. The full license texts are in [`app/assets/licenses/`](app/assets/licenses), and the app shows them under **Settings › About › Open-source licenses**, together with the Dart packages it uses. The app's list is [`app/lib/data/third_party_notices.dart`](app/lib/data/third_party_notices.dart); a test keeps that list, this file and the speech model catalog in step.

## Native libraries (bundled with the app)

| Component | License | Source | Notes |
| --- | --- | --- | --- |
| sherpa-onnx | Apache-2.0 | https://github.com/k2-fsa/sherpa-onnx | Includes kaldi-native-fbank and other k2-fsa components (Apache-2.0). |
| ONNX Runtime | MIT | https://github.com/microsoft/onnxruntime | |
| CrispASR | MIT | https://github.com/CrispStrobe/CrispASR | |
| ggml | MIT | https://github.com/ggml-org/ggml | Built into CrispASR. |
| SpeexDSP | BSD-3-Clause | https://github.com/xiph/speexdsp | Resampler, vendored in `app/native/third_party/speexdsp`. |

## Speech models

Silero VAD ships with the app. The others are downloaded when the user picks a speech preset or a model, from VoxBar's byte-for-byte mirror [huangyingting/voxbar-models](https://huggingface.co/huangyingting/voxbar-models) at a pinned commit, with SHA-256 verification. The mirror carries the same license texts and notices. The app shows each model's license next to its download.

| Component | License | Source | Notice |
| --- | --- | --- | --- |
| Silero VAD | MIT | https://github.com/snakers4/silero-vad | |
| SenseVoice Small | FunASR Model License 1.1 | https://github.com/FunAudioLLM/SenseVoice | SenseVoice Small by Alibaba Group (FunASR / FunAudioLLM); INT8 ONNX export by the sherpa-onnx project. |
| Cohere Transcribe 2.0 | Apache-2.0 | https://huggingface.co/CohereLabs/cohere-transcribe-2.0 | Cohere Transcribe 2.0 and 2.0 Nano by Cohere Labs; GGUF conversion by cstr. |
| GigaAM v3 | MIT | https://github.com/salute-developers/GigaAM | GigaAM by SberDevices (salute-developers); ONNX export by the sherpa-onnx project. |
| WeSpeaker ResNet34-LM | Apache-2.0 | https://github.com/wenet-e2e/wespeaker | WeSpeaker by the WeNet community, trained on VoxCeleb. |
| Streaming Sortformer 4-speaker v2.1 | NVIDIA Open Model License | https://huggingface.co/nvidia/diar_streaming_sortformer_4spk-v2.1 | Licensed by NVIDIA Corporation under the NVIDIA Open Model License. ONNX export, weights unchanged. |
| Ultra Sortformer 8-speaker v1 | NVIDIA Open Model License | https://huggingface.co/mago-ai/ultra_diar_streaming_sortformer_8spk_v1 | Licensed by NVIDIA Corporation under the NVIDIA Open Model License. Derived from NVIDIA Streaming Sortformer by the Ultra-Sortformer project; ONNX export, weights unchanged. |
| Nemotron 3 Diarization | OpenMDW-1.1 | https://huggingface.co/nvidia/Nemotron-3-Diarization | Nemotron 3 Diarization by NVIDIA; INT8 ONNX export. |
| DPDFNet | Apache-2.0 | https://huggingface.co/Ceva-IP/DPDFNet | DPDFNet by Ceva. |

## Fonts

| Component | License | Source |
| --- | --- | --- |
| Inter | OFL-1.1 | https://github.com/rsms/inter |
| Noto Sans SC | OFL-1.1 | https://github.com/notofonts/noto-cjk |
| JetBrains Mono | OFL-1.1 | https://github.com/JetBrains/JetBrainsMono |

## Dart packages

The app's Dart and Flutter packages are listed with their licenses in the app (Settings › About › Open-source licenses), collected by Flutter from `app/pubspec.lock`.

## VoxBar Cloud server image

The server image (`ghcr.io/huangyingting/voxbar-server`) is built on `gcr.io/distroless/static-debian12` and contains the Go standard library (BSD-3-Clause) and these modules:

| Module | License |
| --- | --- |
| github.com/Azure/azure-sdk-for-go/sdk (azcore, azidentity, internal) | MIT |
| github.com/AzureAD/microsoft-authentication-library-for-go | MIT |
| github.com/golang-jwt/jwt/v5 | MIT |
| github.com/google/uuid | BSD-3-Clause |
| github.com/jackc/pgx/v5, pgpassfile, pgservicefile, puddle/v2 | MIT |
| github.com/kylelemons/godebug | Apache-2.0 |
| github.com/pkg/browser | BSD-2-Clause |
| golang.org/x/crypto, x/sync, x/sys, x/text | BSD-3-Clause |
| gopkg.in/yaml.v3 | MIT and Apache-2.0 |
