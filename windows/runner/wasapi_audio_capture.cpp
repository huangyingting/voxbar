#include "wasapi_audio_capture.h"

#include <windows.h>
#include <initguid.h>
#include <combaseapi.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <propsys.h>
#include <functiondiscoverykeys_devpkey.h>

#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <vector>

namespace {

constexpr uint32_t kTargetSampleRate = 16000;

std::string WideToUtf8(const wchar_t* wide) {
  if (!wide || !*wide) return "";
  int len = WideCharToMultiByte(CP_UTF8, 0, wide, -1, nullptr, 0, nullptr, nullptr);
  if (len <= 1) return "";
  std::string out(static_cast<size_t>(len - 1), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide, -1, out.data(), len - 1, nullptr, nullptr);
  return out;
}

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return L"";
  int len = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  if (len <= 1) return L"";
  std::wstring out(static_cast<size_t>(len - 1), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, out.data(), len - 1);
  return out;
}

void WriteWavHeader(std::ofstream& out, uint32_t sample_rate,
                    uint16_t channels, uint16_t bits_per_sample,
                    uint32_t data_bytes) {
  out.seekp(0, std::ios::beg);
  uint32_t byte_rate = sample_rate * channels * (bits_per_sample / 8);
  uint16_t block_align = channels * (bits_per_sample / 8);
  uint32_t chunk_size = 36 + data_bytes;

  out.write("RIFF", 4);
  out.write(reinterpret_cast<const char*>(&chunk_size), 4);
  out.write("WAVE", 4);
  out.write("fmt ", 4);
  uint32_t subchunk1 = 16;
  uint16_t audio_format = 1;  // PCM
  out.write(reinterpret_cast<const char*>(&subchunk1), 4);
  out.write(reinterpret_cast<const char*>(&audio_format), 2);
  out.write(reinterpret_cast<const char*>(&channels), 2);
  out.write(reinterpret_cast<const char*>(&sample_rate), 4);
  out.write(reinterpret_cast<const char*>(&byte_rate), 4);
  out.write(reinterpret_cast<const char*>(&block_align), 2);
  out.write(reinterpret_cast<const char*>(&bits_per_sample), 2);
  out.write("data", 4);
  out.write(reinterpret_cast<const char*>(&data_bytes), 4);
}

std::vector<int16_t> ResampleToMono16k(const std::vector<float>& mono_src,
                                       uint32_t src_rate) {
  if (mono_src.empty() || src_rate == 0) return {};
  if (src_rate == kTargetSampleRate) {
    std::vector<int16_t> out(mono_src.size());
    for (size_t i = 0; i < mono_src.size(); ++i) {
      out[i] = static_cast<int16_t>(std::clamp(mono_src[i], -1.0f, 1.0f) * 32767.0f);
    }
    return out;
  }
  const double ratio = static_cast<double>(src_rate) / kTargetSampleRate;
  const size_t out_len = std::max<size_t>(
      1, static_cast<size_t>(std::floor(mono_src.size() / ratio)));
  std::vector<int16_t> out(out_len);
  for (size_t i = 0; i < out_len; ++i) {
    const double src_pos = i * ratio;
    const size_t idx0 = std::min<size_t>(static_cast<size_t>(src_pos), mono_src.size() - 1);
    const size_t idx1 = std::min<size_t>(idx0 + 1, mono_src.size() - 1);
    const double frac = src_pos - static_cast<double>(idx0);
    const double sample = mono_src[idx0] * (1.0 - frac) + mono_src[idx1] * frac;
    out[i] = static_cast<int16_t>(std::clamp(sample, -1.0, 1.0) * 32767.0);
  }
  return out;
}

}  // namespace

WasapiAudioCapture::WasapiAudioCapture() = default;

WasapiAudioCapture::~WasapiAudioCapture() {
  Stop();
}

void WasapiAudioCapture::RegisterChannel(flutter::BinaryMessenger* messenger) {
  auto method_channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "com.voxbar.app/audio_capture",
          &flutter::StandardMethodCodec::GetInstance());

  method_channel->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "startCapture") {
          std::string mode = "micAndSystem";
          std::string output_path;
          bool mic_en = true;
          bool sys_en = true;
          std::string mic_dev;
          std::string sys_dev;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto get_str = [&](const char* key, std::string& dst) {
              auto it = args->find(flutter::EncodableValue(key));
              if (it != args->end()) {
                if (const auto* v = std::get_if<std::string>(&it->second)) dst = *v;
              }
            };
            auto get_bool = [&](const char* key, bool& dst) {
              auto it = args->find(flutter::EncodableValue(key));
              if (it != args->end()) {
                if (const auto* v = std::get_if<bool>(&it->second)) dst = *v;
              }
            };
            get_str("mode", mode);
            get_str("outputPath", output_path);
            get_bool("micEnabled", mic_en);
            get_bool("systemEnabled", sys_en);
            get_str("micDeviceId", mic_dev);
            get_str("systemDeviceId", sys_dev);
          }
          const bool started =
              Start(mode, output_path, mic_en, sys_en, mic_dev, sys_dev);
          flutter::EncodableMap reply;
          reply[flutter::EncodableValue("ok")] = flutter::EncodableValue(started);
          reply[flutter::EncodableValue("filePath")] =
              flutter::EncodableValue(current_path_);
          reply[flutter::EncodableValue("engine")] =
              flutter::EncodableValue("Windows WASAPI Dual-Channel (16kHz PCM)");
          result->Success(flutter::EncodableValue(reply));
        } else if (call.method_name() == "pauseCapture") {
          Pause();
          result->Success();
        } else if (call.method_name() == "resumeCapture") {
          Resume();
          result->Success();
        } else if (call.method_name() == "stopCapture") {
          const std::string path = Stop();
          flutter::EncodableMap reply;
          reply[flutter::EncodableValue("filePath")] =
              flutter::EncodableValue(path);
          result->Success(flutter::EncodableValue(reply));
        } else if (call.method_name() == "getAudioLevel") {
          result->Success(flutter::EncodableValue(CurrentLevel()));
        } else if (call.method_name() == "getAudioLevels") {
          flutter::EncodableMap reply;
          reply[flutter::EncodableValue("mic")] =
              flutter::EncodableValue(MicLevel());
          reply[flutter::EncodableValue("system")] =
              flutter::EncodableValue(SystemLevel());
          result->Success(flutter::EncodableValue(reply));
        } else if (call.method_name() == "setMicMuted") {
          bool muted = false;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = args->find(flutter::EncodableValue("muted"));
            if (it != args->end()) {
              if (const auto* v = std::get_if<bool>(&it->second)) muted = *v;
            }
          }
          SetMicMuted(muted);
          result->Success(flutter::EncodableValue(muted));
        } else if (call.method_name() == "setCaptureStreamEnabled") {
          std::string ch = "mic";
          bool enabled = true;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto c_it = args->find(flutter::EncodableValue("channel"));
            if (c_it != args->end()) {
              if (const auto* v = std::get_if<std::string>(&c_it->second)) ch = *v;
            }
            auto e_it = args->find(flutter::EncodableValue("enabled"));
            if (e_it != args->end()) {
              if (const auto* v = std::get_if<bool>(&e_it->second)) enabled = *v;
            }
          }
          SetStreamEnabled(ch, enabled);
          result->Success(flutter::EncodableValue(enabled));
        } else if (call.method_name() == "listDevices") {
          flutter::EncodableList list(ListDevices());
          result->Success(flutter::EncodableValue(list));
        } else {
          result->NotImplemented();
        }
      });

  auto event_channel =
      std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(
          messenger, "com.voxbar.app/audio_pcm",
          &flutter::StandardMethodCodec::GetInstance());

  auto handler = std::make_unique<
      flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
      [this](const flutter::EncodableValue*,
             std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&&
                 events)
          -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
        std::lock_guard<std::mutex> lock(sink_mutex_);
        event_sink_ = std::move(events);
        return nullptr;
      },
      [this](const flutter::EncodableValue*)
          -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
        std::lock_guard<std::mutex> lock(sink_mutex_);
        event_sink_.reset();
        return nullptr;
      });
  event_channel->SetStreamHandler(std::move(handler));

  // Intentionally leaked to match FlutterWindow lifetime.
  method_channel.release();
  event_channel.release();
}

bool WasapiAudioCapture::Start(const std::string& mode,
                               const std::string& output_path,
                               bool mic_enabled,
                               bool system_enabled,
                               const std::string& mic_device_id,
                               const std::string& system_device_id) {
  Stop();
  current_path_ = output_path;
  running_.store(true);
  paused_.store(false);
  mic_muted_.store(false);
  mic_enabled_.store(mic_enabled);
  system_enabled_.store(system_enabled);
  mic_level_.store(0.04);
  system_level_.store(0.04);

  {
    std::lock_guard<std::mutex> lock(wav_mutex_);
    total_wav_bytes_ = 0;
    if (!output_path.empty()) {
      wav_file_.open(output_path, std::ios::binary | std::ios::trunc);
      if (wav_file_.is_open()) {
        WriteWavHeader(wav_file_, kTargetSampleRate, 1, 16, 0);
      }
    }
  }

  const bool capture_mic = (mode == "microphone" || mode == "micAndSystem");
  const bool capture_sys = (mode == "systemAudio" || mode == "micAndSystem");

  if (capture_mic) {
    mic_worker_ = std::thread(&WasapiAudioCapture::CaptureChannelLoop, this,
                              false, mic_device_id, true);
  }
  if (capture_sys) {
    system_worker_ = std::thread(&WasapiAudioCapture::CaptureChannelLoop, this,
                                 true, system_device_id, !capture_mic);
  }
  return true;
}

void WasapiAudioCapture::Pause() {
  paused_.store(true);
  mic_level_.store(0.0);
  system_level_.store(0.0);
}

void WasapiAudioCapture::Resume() {
  paused_.store(false);
}

std::string WasapiAudioCapture::Stop() {
  running_.store(false);
  if (mic_worker_.joinable()) {
    mic_worker_.join();
  }
  if (system_worker_.joinable()) {
    system_worker_.join();
  }
  {
    std::lock_guard<std::mutex> lock(wav_mutex_);
    if (wav_file_.is_open()) {
      WriteWavHeader(wav_file_, kTargetSampleRate, 1, 16, total_wav_bytes_);
      wav_file_.close();
    }
  }
  mic_level_.store(0.0);
  system_level_.store(0.0);
  return current_path_;
}

double WasapiAudioCapture::CurrentLevel() const {
  return std::max(mic_level_.load(), system_level_.load());
}

double WasapiAudioCapture::MicLevel() const {
  return mic_level_.load();
}

double WasapiAudioCapture::SystemLevel() const {
  return system_level_.load();
}

void WasapiAudioCapture::SetMicMuted(bool muted) {
  mic_muted_.store(muted);
  if (muted) mic_level_.store(0.0);
}

void WasapiAudioCapture::SetStreamEnabled(const std::string& channel,
                                          bool enabled) {
  if (channel == "mic") {
    mic_enabled_.store(enabled);
    if (!enabled) mic_level_.store(0.0);
  } else if (channel == "system") {
    system_enabled_.store(enabled);
    if (!enabled) system_level_.store(0.0);
  }
}

std::vector<flutter::EncodableValue> WasapiAudioCapture::ListDevices() {
  std::vector<flutter::EncodableValue> devices;
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);

  IMMDeviceEnumerator* enumerator = nullptr;
  if (SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                 CLSCTX_ALL, __uuidof(IMMDeviceEnumerator),
                                 reinterpret_cast<void**>(&enumerator))) &&
      enumerator) {
    auto enumerate = [&](EDataFlow flow, const char* kind) {
      std::string default_id;
      IMMDevice* def_dev = nullptr;
      if (SUCCEEDED(enumerator->GetDefaultAudioEndpoint(flow, eConsole, &def_dev)) &&
          def_dev) {
        LPWSTR wid = nullptr;
        if (SUCCEEDED(def_dev->GetId(&wid)) && wid) {
          default_id = WideToUtf8(wid);
          CoTaskMemFree(wid);
        }
        def_dev->Release();
      }

      IMMDeviceCollection* col = nullptr;
      if (SUCCEEDED(enumerator->EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE, &col)) &&
          col) {
        UINT count = 0;
        col->GetCount(&count);
        for (UINT i = 0; i < count; ++i) {
          IMMDevice* dev = nullptr;
          if (SUCCEEDED(col->Item(i, &dev)) && dev) {
            std::string id;
            std::string name = kind;
            LPWSTR wid = nullptr;
            if (SUCCEEDED(dev->GetId(&wid)) && wid) {
              id = WideToUtf8(wid);
              CoTaskMemFree(wid);
            }
            IPropertyStore* props = nullptr;
            if (SUCCEEDED(dev->OpenPropertyStore(STGM_READ, &props)) && props) {
              PROPVARIANT pv;
              PropVariantInit(&pv);
              if (SUCCEEDED(props->GetValue(PKEY_Device_FriendlyName, &pv)) &&
                  pv.vt == VT_LPWSTR && pv.pwszVal) {
                name = WideToUtf8(pv.pwszVal);
              }
              PropVariantClear(&pv);
              props->Release();
            }
            flutter::EncodableMap entry;
            entry[flutter::EncodableValue("id")] = flutter::EncodableValue(id);
            entry[flutter::EncodableValue("name")] = flutter::EncodableValue(name);
            entry[flutter::EncodableValue("kind")] = flutter::EncodableValue(kind);
            entry[flutter::EncodableValue("isDefault")] =
                flutter::EncodableValue(id == default_id);
            devices.emplace_back(entry);
            dev->Release();
          }
        }
        col->Release();
      }
    };

    enumerate(eCapture, "mic");
    enumerate(eRender, "system");
    enumerator->Release();
  }

  CoUninitialize();
  return devices;
}

void WasapiAudioCapture::EmitPcmFrame(const std::string& channel,
                                      const std::vector<int16_t>& mono16k,
                                      double rms) {
  if (mono16k.empty()) return;
  std::lock_guard<std::mutex> lock(sink_mutex_);
  if (!event_sink_) return;

  const auto* raw_bytes = reinterpret_cast<const uint8_t*>(mono16k.data());
  std::vector<uint8_t> byte_vec(raw_bytes,
                                raw_bytes + mono16k.size() * sizeof(int16_t));
  const auto now_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                          std::chrono::system_clock::now().time_since_epoch())
                          .count();

  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("channel")] = flutter::EncodableValue(channel);
  payload[flutter::EncodableValue("sampleRate")] =
      flutter::EncodableValue(static_cast<int32_t>(kTargetSampleRate));
  payload[flutter::EncodableValue("rms")] = flutter::EncodableValue(rms);
  payload[flutter::EncodableValue("timestampMs")] =
      flutter::EncodableValue(static_cast<int64_t>(now_ms));
  payload[flutter::EncodableValue("pcm16")] = flutter::EncodableValue(byte_vec);
  event_sink_->Success(flutter::EncodableValue(payload));
}

void WasapiAudioCapture::CaptureChannelLoop(bool is_loopback,
                                            std::string device_id,
                                            bool write_wav) {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);

  IMMDeviceEnumerator* enumerator = nullptr;
  IMMDevice* device = nullptr;
  IAudioClient* audio_client = nullptr;
  IAudioCaptureClient* capture_client = nullptr;
  WAVEFORMATEX* mix_format = nullptr;

  const EDataFlow flow = is_loopback ? eRender : eCapture;
  const DWORD stream_flags = is_loopback ? AUDCLNT_STREAMFLAGS_LOOPBACK : 0;
  const std::string channel_name = is_loopback ? "system" : "mic";

  HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                                __uuidof(IMMDeviceEnumerator),
                                reinterpret_cast<void**>(&enumerator));
  if (SUCCEEDED(hr) && enumerator) {
    if (!device_id.empty()) {
      const std::wstring wid = Utf8ToWide(device_id);
      hr = enumerator->GetDevice(wid.c_str(), &device);
      if (FAILED(hr) || !device) {
        hr = enumerator->GetDefaultAudioEndpoint(flow, eConsole, &device);
      }
    } else {
      hr = enumerator->GetDefaultAudioEndpoint(flow, eConsole, &device);
    }
  }
  if (SUCCEEDED(hr) && device) {
    hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                          reinterpret_cast<void**>(&audio_client));
  }
  if (SUCCEEDED(hr) && audio_client) {
    hr = audio_client->GetMixFormat(&mix_format);
  }
  if (SUCCEEDED(hr) && audio_client && mix_format) {
    const REFERENCE_TIME buffer_duration = 10000000;  // 1s
    hr = audio_client->Initialize(AUDCLNT_SHAREMODE_SHARED, stream_flags,
                                  buffer_duration, 0, mix_format, nullptr);
  }
  if (SUCCEEDED(hr) && audio_client) {
    hr = audio_client->GetService(__uuidof(IAudioCaptureClient),
                                  reinterpret_cast<void**>(&capture_client));
  }

  const uint32_t sample_rate = mix_format ? mix_format->nSamplesPerSec : 48000;
  const uint16_t channels = mix_format ? mix_format->nChannels : 2;
  std::vector<int16_t> chunk_accum;
  chunk_accum.reserve(3200);  // ~200ms at 16kHz

  if (SUCCEEDED(hr) && audio_client && capture_client) {
    audio_client->Start();
    while (running_.load()) {
      Sleep(20);
      UINT32 packet_length = 0;
      if (FAILED(capture_client->GetNextPacketSize(&packet_length))) {
        break;
      }
      while (packet_length > 0 && running_.load()) {
        BYTE* data = nullptr;
        UINT32 frames = 0;
        DWORD flags = 0;
        if (FAILED(capture_client->GetBuffer(&data, &frames, &flags, nullptr,
                                             nullptr))) {
          break;
        }

        const bool stream_active =
            !paused_.load() &&
            (is_loopback ? system_enabled_.load()
                         : (mic_enabled_.load() && !mic_muted_.load()));

        if (stream_active && data && frames > 0 && mix_format) {
          std::vector<float> mono(frames, 0.0f);
          const bool is_float =
              (mix_format->wFormatTag == WAVE_FORMAT_IEEE_FLOAT) ||
              (mix_format->wBitsPerSample == 32);

          if ((flags & AUDCLNT_BUFFERFLAGS_SILENT) == 0) {
            if (is_float) {
              const auto* f = reinterpret_cast<const float*>(data);
              for (UINT32 i = 0; i < frames; ++i) {
                float sum = 0.0f;
                for (uint16_t c = 0; c < channels; ++c) {
                  sum += f[static_cast<size_t>(i) * channels + c];
                }
                mono[i] = std::clamp(sum / std::max<uint16_t>(1, channels), -1.0f, 1.0f);
              }
            } else if (mix_format->wBitsPerSample == 16) {
              const auto* s16 = reinterpret_cast<const int16_t*>(data);
              for (UINT32 i = 0; i < frames; ++i) {
                float sum = 0.0f;
                for (uint16_t c = 0; c < channels; ++c) {
                  sum += s16[static_cast<size_t>(i) * channels + c] / 32768.0f;
                }
                mono[i] = std::clamp(sum / std::max<uint16_t>(1, channels), -1.0f, 1.0f);
              }
            }
          }

          auto pcm16k = ResampleToMono16k(mono, sample_rate);
          double sum_sq = 0.0;
          for (int16_t s : pcm16k) {
            const double norm = s / 32768.0;
            sum_sq += norm * norm;
          }
          const double rms =
              pcm16k.empty() ? 0.0 : std::sqrt(sum_sq / pcm16k.size());
          const double level = std::clamp(rms * 3.2, 0.02, 1.0);
          if (is_loopback) {
            system_level_.store(level);
          } else {
            mic_level_.store(level);
          }

          if (write_wav) {
            std::lock_guard<std::mutex> lock(wav_mutex_);
            if (wav_file_.is_open()) {
              const uint32_t bytes =
                  static_cast<uint32_t>(pcm16k.size() * sizeof(int16_t));
              wav_file_.write(reinterpret_cast<const char*>(pcm16k.data()), bytes);
              total_wav_bytes_ += bytes;
            }
          }

          chunk_accum.insert(chunk_accum.end(), pcm16k.begin(), pcm16k.end());
          if (chunk_accum.size() >= 1600) {  // ~100ms chunks for TalkBar VAD
            double c_sq = 0.0;
            for (int16_t s : chunk_accum) {
              const double n = s / 32768.0;
              c_sq += n * n;
            }
            const double c_rms = std::sqrt(c_sq / chunk_accum.size());
            EmitPcmFrame(channel_name, chunk_accum, c_rms);
            chunk_accum.clear();
          }
        }

        capture_client->ReleaseBuffer(frames);
        if (FAILED(capture_client->GetNextPacketSize(&packet_length))) {
          break;
        }
      }
    }
    audio_client->Stop();
  }

  if (mix_format) CoTaskMemFree(mix_format);
  if (capture_client) capture_client->Release();
  if (audio_client) audio_client->Release();
  if (device) device->Release();
  if (enumerator) enumerator->Release();
  CoUninitialize();
}

