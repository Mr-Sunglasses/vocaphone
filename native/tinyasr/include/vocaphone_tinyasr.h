#ifndef VOCAPHONE_TINYASR_H
#define VOCAPHONE_TINYASR_H

// vocaphone's TinyASR engine, one static library for Android and iOS.
// Implemented in native/tinyasr/src. Audio is mono 16 kHz float in [-1, 1].

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct VocaPhoneTinyAsr VocaPhoneTinyAsr;
typedef struct VocaPhoneTinyAsrTranscript VocaPhoneTinyAsrTranscript;

// Loads a model (.tzf), TinyASR's Silero VAD and, for a model with several
// languages, tinylid (detector; NULL or "" for a model with one). Returns NULL
// and writes why to error when it cannot.
VocaPhoneTinyAsr *vocaphone_tinyasr_create(const char *model, const char *vad, const char *detector,
                                           int32_t threads, char *error, size_t error_length);
void vocaphone_tinyasr_destroy(VocaPhoneTinyAsr *engine);

// Recognizes samples in whichever of languages is spoken, listening again after
// each pause. languages: comma-separated codes, the user's own first. One code
// is used without detection; NULL, "" or none of the model's allows them all.
// Returns NULL and writes why to error when it cannot; silence is a transcript
// with no text. Call it from one thread at a time.
VocaPhoneTinyAsrTranscript *vocaphone_tinyasr_decode(const VocaPhoneTinyAsr *engine,
                                                     const float *samples, size_t count,
                                                     const char *languages, char *error,
                                                     size_t error_length);

// UTF-8, valid until the transcript is freed. The language is the code, as
// passed in, of the one most of the text is in, or "".
const char *vocaphone_tinyasr_text(const VocaPhoneTinyAsrTranscript *transcript);
const char *vocaphone_tinyasr_language(const VocaPhoneTinyAsrTranscript *transcript);
void vocaphone_tinyasr_transcript_free(VocaPhoneTinyAsrTranscript *transcript);

#ifdef __cplusplus
}
#endif

#endif
