// Decodes the audio of a recording (m4a, mp3, aac, wma, mp4, ...) to a
// 16 kHz mono PCM16 WAV with Media Foundation, which also resamples and
// downmixes (MF_SOURCE_READER_ENABLE_AUDIO_PROCESSING).

// MF_SOURCE_READER_ENABLE_AUDIO_PROCESSING needs Windows 8 or later.
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#ifndef WINVER
#define WINVER 0x0A00
#endif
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
  IMFAttributes* attrs = nullptr;
  IMFSourceReader* reader = nullptr;
  IMFMediaType* type = nullptr;
  int32_t result = -1;
  vx_wav w = {nullptr, 0};
  FILE* out = nullptr;

  do {
    if (FAILED(MFCreateAttributes(&attrs, 1)) ||
        FAILED(attrs->SetUINT32(MF_SOURCE_READER_ENABLE_AUDIO_PROCESSING,
                                TRUE))) {
      voxbar_set_error("decode", "Media Foundation is unavailable");
      break;
    }
    const std::wstring src = Wide(in_path);
    if (FAILED(MFCreateSourceReaderFromURL(src.c_str(), attrs, &reader))) {
      voxbar_set_error("decode", "not a recording this computer can read");
      break;
    }
    reader->SetStreamSelection(MF_SOURCE_READER_ALL_STREAMS, FALSE);
    if (FAILED(reader->SetStreamSelection(
            MF_SOURCE_READER_FIRST_AUDIO_STREAM, TRUE))) {
      voxbar_set_error("decode", "no audio in this file");
      break;
    }
    if (FAILED(MFCreateMediaType(&type)) ||
        FAILED(type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio)) ||
        FAILED(type->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM)) ||
        FAILED(type->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, 1)) ||
        FAILED(type->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, VX_DEC_RATE)) ||
        FAILED(type->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16)) ||
        FAILED(type->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, 2)) ||
        FAILED(type->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND,
                               VX_DEC_RATE * 2)) ||
        FAILED(reader->SetCurrentMediaType(
            MF_SOURCE_READER_FIRST_AUDIO_STREAM, nullptr, type))) {
      voxbar_set_error("decode", "cannot convert this audio");
      break;
    }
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
            vx_wav_write(&w, reinterpret_cast<const int16_t*>(data),
                         length / 2);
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
    result = vx_wav_close(&w);
    out = nullptr;
  } while (false);

  if (out) {
    fclose(out);
    _wremove(Wide(out_path).c_str());
  }
  Release(type);
  Release(reader);
  Release(attrs);
  MFShutdown();
  if (SUCCEEDED(co)) CoUninitialize();
  return result;
}
