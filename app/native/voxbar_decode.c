/* Decodes the audio of a recording (m4a, mp3, aac, mp4, ...) to a 16 kHz
 * mono PCM16 WAV with the platform's own codecs: Android's NDK media
 * codecs, Apple's ExtAudioFile; Windows is in voxbar_decode_win.cpp. Other
 * platforms (Linux) return -2 and VoxBar uses ffmpeg or GStreamer. */

#include <stdint.h>

#include "voxbar_decode_wav.h"
#include "voxbar_internal.h"

#if defined(__ANDROID__)

#include <fcntl.h>
#include <media/NdkMediaCodec.h>
#include <media/NdkMediaExtractor.h>
#include <media/NdkMediaFormat.h>
#include <sys/stat.h>
#include <unistd.h>

/* AMEDIAFORMAT_KEY_PCM_ENCODING (API 28), by name for older NDK levels. */
#define VX_KEY_PCM_ENCODING "pcm-encoding"
#define VX_ENCODING_PCM_16BIT 2
#define VX_ENCODING_PCM_FLOAT 4

typedef struct {
  int32_t rate, channels, encoding;
  int rs_ready;
  vx_resampler rs;
  float* mono;
  size_t mono_cap;
} vx_android_out;

static int vx_android_samples(vx_android_out* o, const uint8_t* data,
                              size_t size, vx_wav* w) {
  if (o->rate <= 0 || o->channels <= 0) return 0;
  if (!o->rs_ready) {
    if (!vx_rs_init(&o->rs, o->rate)) return 0;
    o->rs_ready = 1;
  }
  const size_t bytes = o->encoding == VX_ENCODING_PCM_FLOAT ? 4 : 2;
  const size_t frames = size / (bytes * (size_t)o->channels);
  if (frames > o->mono_cap) {
    float* grown = (float*)realloc(o->mono, frames * sizeof(float));
    if (!grown) return 0;
    o->mono = grown;
    o->mono_cap = frames;
  }
  for (size_t i = 0; i < frames; i++) {
    double sum = 0.0;
    for (int c = 0; c < o->channels; c++) {
      const size_t at = (i * (size_t)o->channels + (size_t)c) * bytes;
      if (bytes == 4) {
        float v;
        memcpy(&v, data + at, 4);
        sum += v;
      } else {
        int16_t v;
        memcpy(&v, data + at, 2);
        sum += v / 32768.0;
      }
    }
    o->mono[i] = (float)(sum / o->channels);
  }
  return vx_rs_push(&o->rs, o->mono, frames, 0, w);
}

static void vx_android_format(vx_android_out* o, AMediaFormat* f) {
  int32_t v;
  if (AMediaFormat_getInt32(f, AMEDIAFORMAT_KEY_SAMPLE_RATE, &v) && v > 0) {
    if (o->rs_ready && v != o->rate) {
      vx_rs_free(&o->rs);
      o->rs_ready = 0;
    }
    o->rate = v;
  }
  if (AMediaFormat_getInt32(f, AMEDIAFORMAT_KEY_CHANNEL_COUNT, &v) && v > 0) {
    o->channels = v;
  }
  if (AMediaFormat_getInt32(f, VX_KEY_PCM_ENCODING, &v)) o->encoding = v;
}

VOXBAR_EXPORT int32_t voxbar_decode_audio_file(const char* in_path,
                                               const char* out_path) {
  voxbar_clear_error();
  if (!in_path || !out_path) {
    voxbar_set_error("invalid argument", "input or output path");
    return -1;
  }
  const int fd = open(in_path, O_RDONLY);
  if (fd < 0) {
    voxbar_set_error("decode", "cannot open the audio file");
    return -1;
  }
  struct stat st;
  fstat(fd, &st);
  AMediaExtractor* ex = AMediaExtractor_new();
  AMediaCodec* codec = NULL;
  AMediaFormat* track_format = NULL;
  vx_wav w = {0};
  vx_android_out o = {0, 0, VX_ENCODING_PCM_16BIT, 0, {0}, NULL, 0};
  int32_t result = -1;

  if (AMediaExtractor_setDataSourceFd(ex, fd, 0, st.st_size) != AMEDIA_OK) {
    voxbar_set_error("decode", "not a recording this device can read");
    goto done;
  }
  const char* mime = NULL;
  const size_t tracks = AMediaExtractor_getTrackCount(ex);
  for (size_t i = 0; i < tracks; i++) {
    AMediaFormat* f = AMediaExtractor_getTrackFormat(ex, i);
    const char* m = NULL;
    if (AMediaFormat_getString(f, AMEDIAFORMAT_KEY_MIME, &m) && m &&
        strncmp(m, "audio/", 6) == 0) {
      AMediaExtractor_selectTrack(ex, i);
      track_format = f;
      mime = m;
      break;
    }
    AMediaFormat_delete(f);
  }
  if (!track_format) {
    voxbar_set_error("decode", "no audio in this file");
    goto done;
  }
  vx_android_format(&o, track_format);
  codec = AMediaCodec_createDecoderByType(mime);
  if (!codec ||
      AMediaCodec_configure(codec, track_format, NULL, NULL, 0) != AMEDIA_OK ||
      AMediaCodec_start(codec) != AMEDIA_OK) {
    voxbar_set_error("decode", "no decoder for this audio format");
    goto done;
  }
  if (!vx_wav_open(&w, fopen(out_path, "wb"))) {
    voxbar_set_error("decode", "cannot write the WAV file");
    goto done;
  }

  int input_done = 0, output_done = 0, idle = 0;
  while (!output_done) {
    if (!input_done) {
      const ssize_t ib = AMediaCodec_dequeueInputBuffer(codec, 10000);
      if (ib >= 0) {
        size_t cap = 0;
        uint8_t* buf = AMediaCodec_getInputBuffer(codec, (size_t)ib, &cap);
        const ssize_t n = AMediaExtractor_readSampleData(ex, buf, cap);
        if (n < 0) {
          AMediaCodec_queueInputBuffer(codec, (size_t)ib, 0, 0, 0,
                                       AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM);
          input_done = 1;
        } else {
          AMediaCodec_queueInputBuffer(codec, (size_t)ib, 0, (size_t)n,
                                       (uint64_t)AMediaExtractor_getSampleTime(ex),
                                       0);
          AMediaExtractor_advance(ex);
        }
      }
    }
    AMediaCodecBufferInfo info;
    const ssize_t ob = AMediaCodec_dequeueOutputBuffer(codec, &info, 10000);
    if (ob >= 0) {
      idle = 0;
      if (info.size > 0) {
        size_t cap = 0;
        uint8_t* buf = AMediaCodec_getOutputBuffer(codec, (size_t)ob, &cap);
        if (buf && !vx_android_samples(&o, buf + info.offset,
                                        (size_t)info.size, &w)) {
          AMediaCodec_releaseOutputBuffer(codec, (size_t)ob, false);
          voxbar_set_error("decode", "out of memory");
          goto done;
        }
      }
      if (info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM) output_done = 1;
      AMediaCodec_releaseOutputBuffer(codec, (size_t)ob, false);
    } else if (ob == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED) {
      AMediaFormat* f = AMediaCodec_getOutputFormat(codec);
      vx_android_format(&o, f);
      AMediaFormat_delete(f);
    } else if (ob == AMEDIACODEC_INFO_TRY_AGAIN_LATER && input_done) {
      if (++idle > 500) break; /* 5 s without output after the input ended */
    }
  }
  if (o.rs_ready) vx_rs_push(&o.rs, NULL, 0, 1, &w);
  result = vx_wav_close(&w);

done:
  if (w.f) {
    fclose(w.f);
    remove(out_path);
  }
  if (o.rs_ready) vx_rs_free(&o.rs);
  free(o.mono);
  if (codec) {
    AMediaCodec_stop(codec);
    AMediaCodec_delete(codec);
  }
  if (track_format) AMediaFormat_delete(track_format);
  AMediaExtractor_delete(ex);
  close(fd);
  return result;
}

#elif defined(__APPLE__)

#include <AudioToolbox/AudioToolbox.h>

VOXBAR_EXPORT int32_t voxbar_decode_audio_file(const char* in_path,
                                               const char* out_path) {
  voxbar_clear_error();
  if (!in_path || !out_path) {
    voxbar_set_error("invalid argument", "input or output path");
    return -1;
  }
  CFURLRef url = CFURLCreateFromFileSystemRepresentation(
      NULL, (const UInt8*)in_path, (CFIndex)strlen(in_path), false);
  ExtAudioFileRef af = NULL;
  OSStatus st = url ? ExtAudioFileOpenURL(url, &af) : -1;
  if (url) CFRelease(url);
  if (st != noErr || !af) {
    voxbar_set_error("decode", "not a recording this device can read");
    return -1;
  }
  /* ExtAudioFile converts to the client format: 16 kHz mono PCM16. */
  AudioStreamBasicDescription c;
  memset(&c, 0, sizeof(c));
  c.mSampleRate = VX_DEC_RATE;
  c.mFormatID = kAudioFormatLinearPCM;
  c.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked;
  c.mBytesPerPacket = 2;
  c.mFramesPerPacket = 1;
  c.mBytesPerFrame = 2;
  c.mChannelsPerFrame = 1;
  c.mBitsPerChannel = 16;
  if (ExtAudioFileSetProperty(af, kExtAudioFileProperty_ClientDataFormat,
                              sizeof(c), &c) != noErr) {
    ExtAudioFileDispose(af);
    voxbar_set_error("decode", "cannot convert this audio");
    return -1;
  }
  vx_wav w;
  if (!vx_wav_open(&w, fopen(out_path, "wb"))) {
    ExtAudioFileDispose(af);
    voxbar_set_error("decode", "cannot write the WAV file");
    return -1;
  }
  int16_t buf[4096];
  for (;;) {
    AudioBufferList bl;
    bl.mNumberBuffers = 1;
    bl.mBuffers[0].mNumberChannels = 1;
    bl.mBuffers[0].mDataByteSize = sizeof(buf);
    bl.mBuffers[0].mData = buf;
    UInt32 frames = sizeof(buf) / sizeof(buf[0]);
    if (ExtAudioFileRead(af, &frames, &bl) != noErr) {
      ExtAudioFileDispose(af);
      fclose(w.f);
      remove(out_path);
      voxbar_set_error("decode", "the audio stopped decoding");
      return -1;
    }
    if (frames == 0) break;
    vx_wav_write(&w, buf, frames);
  }
  ExtAudioFileDispose(af);
  return vx_wav_close(&w);
}

#elif !defined(_WIN32)

VOXBAR_EXPORT int32_t voxbar_decode_audio_file(const char* in_path,
                                               const char* out_path) {
  (void)in_path;
  (void)out_path;
  voxbar_set_error("decode", "no built-in decoder on this platform");
  return -2;
}

#endif
