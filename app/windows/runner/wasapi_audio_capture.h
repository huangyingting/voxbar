#ifndef RUNNER_WASAPI_AUDIO_CAPTURE_H_
#define RUNNER_WASAPI_AUDIO_CAPTURE_H_

#include <windows.h>

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <fstream>
#include <functional>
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
template <typename T>
class EventChannel;
template <typename T>
class MethodChannel;
}

class WasapiAudioCapture {
 public:
  WasapiAudioCapture();
  ~WasapiAudioCapture();

  void RegisterChannel(flutter::BinaryMessenger* messenger, HWND hwnd);
  bool HandleWindowMessage(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam);
  void ShutdownSync();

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
  static constexpr UINT kMsgDrainPcm = WM_APP + 201;
  static constexpr UINT kMsgRunUiTasks = WM_APP + 202;
  static constexpr size_t kMaxPendingPcmFrames = 24;

  struct PendingPcmFrame {
    std::string channel;
    std::vector<uint8_t> pcm16;
    double rms;
    int64_t timestamp_ms;
  };

  void EnsureControlThreadStarted();
  void EnqueueControlTask(std::function<void()> task);
  void PostUiTask(std::function<void()> task);
  void DrainPendingPcm();
  void DrainUiTasks();

  void CaptureChannelLoop(bool is_loopback,
                          std::string device_id,
                          bool write_wav);
  void EmitPcmFrame(const std::string& channel,
                    const std::vector<int16_t>& mono16k,
                    double rms);

  std::atomic<HWND> hwnd_{nullptr};
  std::atomic<bool> shutting_down_{false};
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

  std::mutex pcm_queue_mutex_;
  std::deque<PendingPcmFrame> pending_pcm_;
  std::atomic<bool> drain_pcm_posted_{false};

  std::mutex ui_tasks_mutex_;
  std::deque<std::function<void()>> ui_tasks_;
  std::atomic<bool> ui_tasks_posted_{false};

  std::mutex control_mutex_;
  std::condition_variable control_cv_;
  std::deque<std::function<void()>> control_tasks_;
  bool control_stop_{false};
  std::thread control_thread_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> method_channel_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>> event_channel_;

  std::thread mic_worker_;
  std::thread system_worker_;
};

#endif  // RUNNER_WASAPI_AUDIO_CAPTURE_H_

