// Decodes the audio of a recording (m4a, mp3, aac, wma, mp4, ...) to a
// 16 kHz mono PCM16 WAV: Media Foundation decodes to float at the file's
// own rate and channels; downmixing and resampling are ours.

#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>

#include <cstdint>
#include <string>

extern "C" {
#include "voxbar_decode_wav.h"
#include "voxbar_internal.h"
}

namespace {

std::wstring Wide(const char* utf8) {
  const int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
  std::wstring out(n > 0 ? n - 1 : 0, L'\0');
  if (n > 1) MultiByteToWideChar(CP_UTF8, 0, utf8, -1, out.data(), n);
  return out;
}

template <typename T>
void Release(T*& p) {
  if (p) {
    p->Release();
    p = nullptr;
  }
}

}  // namespace

extern "C" VOXBAR_EXPORT int32_t voxbar_decode_audio_file(const char* in_path,
                                                         const char* out_path) {
  voxbar_clear_error();
  if (!in_path || !out_path) {
    voxbar_set_error("invalid argument", "input or output path");
    return -1;
  }
  const HRESULT co = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  if (FAILED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) {
    if (SUCCEEDED(co)) CoUninitialize();
    voxbar_set_error("decode", "Media Foundation is unavailable");
    return -1;
  }
  IMFSourceReader* reader = nullptr;
  IMFMediaType* type = nullptr;
  IMFMediaType* actual = nullptr;
  int32_t result = -1;
  vx_wav w = {nullptr, 0};
  FILE* out = nullptr;
  vx_resampler rs;
  bool rs_ready = false;
  float* mono = nullptr;
  size_t mono_cap = 0;

  do {
    const std::wstring src = Wide(in_path);
    if (FAILED(MFCreateSourceReaderFromURL(src.c_str(), nullptr, &reader))) {
      voxbar_set_error("decode", "not a recording this computer can read");
      break;
    }
    reader->SetStreamSelection(MF_SOURCE_READER_ALL_STREAMS, FALSE);
    if (FAILED(reader->SetStreamSelection(
            MF_SOURCE_READER_FIRST_AUDIO_STREAM, TRUE))) {
      voxbar_set_error("decode", "no audio in this file");
      break;
    }
    // Decoded to float, at the file's own rate and channels.
    UINT32 rate = 0, channels = 0;
    if (FAILED(MFCreateMediaType(&type)) ||
        FAILED(type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio)) ||
        FAILED(type->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_Float)) ||
        FAILED(reader->SetCurrentMediaType(
            MF_SOURCE_READER_FIRST_AUDIO_STREAM, nullptr, type)) ||
        FAILED(reader->GetCurrentMediaType(MF_SOURCE_READER_FIRST_AUDIO_STREAM,
                                           &actual)) ||
        FAILED(actual->GetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, &rate)) ||
        FAILED(actual->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS, &channels)) ||
        rate == 0 || channels == 0) {
      voxbar_set_error("decode", "cannot decode this audio");
      break;
    }
    if (!vx_rs_init(&rs, (int)rate)) {
      voxbar_set_error("decode", "out of memory");
      break;
    }
    rs_ready = true;
    const std::wstring dst = Wide(out_path);
    out = _wfopen(dst.c_str(), L"wb");
    if (!vx_wav_open(&w, out)) {
      voxbar_set_error("decode", "cannot write the WAV file");
      break;
    }
    bool failed = false;
    for (;;) {
      DWORD flags = 0;
      IMFSample* sample = nullptr;
      if (FAILED(reader->ReadSample(MF_SOURCE_READER_FIRST_AUDIO_STREAM, 0,
                                    nullptr, &flags, nullptr, &sample))) {
        failed = true;
        break;
      }
      if (sample) {
        IMFMediaBuffer* buffer = nullptr;
        if (SUCCEEDED(sample->ConvertToContiguousBuffer(&buffer))) {
          BYTE* data = nullptr;
          DWORD length = 0;
          if (SUCCEEDED(buffer->Lock(&data, nullptr, &length))) {
            const float* f = reinterpret_cast<const float*>(data);
            const size_t frames = length / (sizeof(float) * channels);
            if (frames > mono_cap) {
              float* grown =
                  static_cast<float*>(realloc(mono, frames * sizeof(float)));
              if (grown) {
                mono = grown;
                mono_cap = frames;
              }
            }
            if (frames <= mono_cap) {
              for (size_t i = 0; i < frames; i++) {
                double sum = 0;
                for (UINT32 c = 0; c < channels; c++) sum += f[i * channels + c];
                mono[i] = static_cast<float>(sum / channels);
              }
              vx_rs_push(&rs, mono, frames, 0, &w);
            }
            buffer->Unlock();
          }
          Release(buffer);
        }
        Release(sample);
      }
      if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    }
    if (failed) {
      voxbar_set_error("decode", "the audio stopped decoding");
      break;
    }
    vx_rs_push(&rs, nullptr, 0, 1, &w);
    result = vx_wav_close(&w);
    out = nullptr;
  } while (false);

  if (out) {
    fclose(out);
    _wremove(Wide(out_path).c_str());
  }
  if (rs_ready) vx_rs_free(&rs);
  free(mono);
  Release(actual);
  Release(type);
  Release(reader);
  MFShutdown();
  if (SUCCEEDED(co)) CoUninitialize();
  return result;
}
