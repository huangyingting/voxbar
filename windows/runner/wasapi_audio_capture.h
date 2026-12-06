#ifndef RUNNER_WASAPI_AUDIO_CAPTURE_H_
#define RUNNER_WASAPI_AUDIO_CAPTURE_H_

#include <atomic>
#include <cstdint>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace flutter {
class BinaryMessenger;
class EncodableValue;
template <typename T>
class EventSink;
}

class WasapiAudioCapture {
 public:
  WasapiAudioCapture();
  ~WasapiAudioCapture();

  void RegisterChannel(flutter::BinaryMessenger* messenger);

  bool Start(const std::string& mode,
             const std::string& output_path,
             bool mic_enabled,
             bool system_enabled,
             const std::string& mic_device_id,
             const std::string& system_device_id);
  void Pause();
  void Resume();
  std::string Stop();
  double CurrentLevel() const;
  double MicLevel() const;
  double SystemLevel() const;
  void SetMicMuted(bool muted);
  void SetStreamEnabled(const std::string& channel, bool enabled);
  std::vector<flutter::EncodableValue> ListDevices();

 private:
  void CaptureChannelLoop(bool is_loopback,
                          std::string device_id,
                          bool write_wav);
  void EmitPcmFrame(const std::string& channel,
                    const std::vector<int16_t>& mono16k,
                    double rms);

  std::atomic<bool> running_{false};
  std::atomic<bool> paused_{false};
  std::atomic<bool> mic_muted_{false};
  std::atomic<bool> mic_enabled_{true};
  std::atomic<bool> system_enabled_{true};
  std::atomic<double> mic_level_{0.0};
  std::atomic<double> system_level_{0.0};

  std::string current_path_;
  std::mutex wav_mutex_;
  std::ofstream wav_file_;
  uint32_t total_wav_bytes_{0};

  std::mutex sink_mutex_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> event_sink_;

  std::thread mic_worker_;
  std::thread system_worker_;
};

#endif  // RUNNER_WASAPI_AUDIO_CAPTURE_H_

