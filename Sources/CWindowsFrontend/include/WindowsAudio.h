#ifndef MINI_RTS_WINDOWS_AUDIO_H
#define MINI_RTS_WINDOWS_AUDIO_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MRTSWindowsAudio MRTSWindowsAudio;

// Returns null when initialization or playlist discovery fails. Decoder failures
// discovered later disable music; callers should always keep the game running.
MRTSWindowsAudio *mrts_windows_audio_create(void);
void mrts_windows_audio_update(MRTSWindowsAudio *audio);
void mrts_windows_audio_set_volume(MRTSWindowsAudio *audio, float volume);
float mrts_windows_audio_get_volume(const MRTSWindowsAudio *audio);
void mrts_windows_audio_destroy(MRTSWindowsAudio *audio);

#ifdef __cplusplus
}
#endif

#endif
