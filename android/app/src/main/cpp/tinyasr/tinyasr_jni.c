// JNI bridge from TinyAsrEngine.kt to native/tinyasr, vocaphone's layer over
// Telegram's TinyASR. The engine itself is Rust, linked in statically; what it
// decides -- languages, pauses -- is in native/tinyasr/src and shared with iOS.
// Only the full and x flavors build this; see ../whisper/CMakeLists.txt.

#include <jni.h>
#include <stdint.h>
#include <string.h>

#include "vocaphone_tinyasr.h"

#define ERROR_LENGTH 256

static void throw_java(JNIEnv *jni, const char *message) {
    jclass type = (*jni)->FindClass(jni, "java/lang/IllegalStateException");
    if (type) (*jni)->ThrowNew(jni, type, message);
}

// The bytes as they are, for Kotlin to read as UTF-8: NewStringUTF takes
// "modified" UTF-8, which aborts on a character outside the basic plane.
static jbyteArray bytes(JNIEnv *jni, const char *text) {
    jsize length = (jsize) strlen(text);
    jbyteArray array = (*jni)->NewByteArray(jni, length);
    if (array) (*jni)->SetByteArrayRegion(jni, array, 0, length, (const jbyte *) text);
    return array;
}

JNIEXPORT jlong JNICALL
Java_com_vocahq_vocaphone_local_TinyAsrEngine_nativeCreate(
    JNIEnv *jni, jclass type, jstring model, jstring vad, jstring detector, jint threads) {
    (void) type;
    const char *model_path = (*jni)->GetStringUTFChars(jni, model, NULL);
    const char *vad_path = (*jni)->GetStringUTFChars(jni, vad, NULL);
    const char *detector_path = (*jni)->GetStringUTFChars(jni, detector, NULL);
    VocaPhoneTinyAsr *engine = NULL;
    char error[ERROR_LENGTH] = "out of memory";
    if (model_path && vad_path && detector_path) {
        engine = vocaphone_tinyasr_create(
            model_path, vad_path, detector_path, threads, error, sizeof(error));
    }
    if (model_path) (*jni)->ReleaseStringUTFChars(jni, model, model_path);
    if (vad_path) (*jni)->ReleaseStringUTFChars(jni, vad, vad_path);
    if (detector_path) (*jni)->ReleaseStringUTFChars(jni, detector, detector_path);
    if (!engine && !(*jni)->ExceptionCheck(jni)) throw_java(jni, error);
    return (jlong) (intptr_t) engine;
}

// Returns {text, language}, each as UTF-8 bytes.
JNIEXPORT jobjectArray JNICALL
Java_com_vocahq_vocaphone_local_TinyAsrEngine_nativeDecode(
    JNIEnv *jni, jclass type, jlong handle, jfloatArray samples, jstring languages) {
    (void) type;
    const VocaPhoneTinyAsr *engine = (const VocaPhoneTinyAsr *) (intptr_t) handle;
    jsize count = (*jni)->GetArrayLength(jni, samples);
    const char *codes = (*jni)->GetStringUTFChars(jni, languages, NULL);
    if (!codes) return NULL;
    jfloat *audio = (*jni)->GetFloatArrayElements(jni, samples, NULL);
    if (!audio) {
        (*jni)->ReleaseStringUTFChars(jni, languages, codes);
        return NULL;
    }
    char error[ERROR_LENGTH] = "";
    VocaPhoneTinyAsrTranscript *transcript =
        vocaphone_tinyasr_decode(engine, audio, (size_t) count, codes, error, sizeof(error));
    (*jni)->ReleaseFloatArrayElements(jni, samples, audio, JNI_ABORT);
    (*jni)->ReleaseStringUTFChars(jni, languages, codes);
    if (!transcript) {
        throw_java(jni, error);
        return NULL;
    }

    jobjectArray result = NULL;
    jbyteArray text = bytes(jni, vocaphone_tinyasr_text(transcript));
    jbyteArray language = text ? bytes(jni, vocaphone_tinyasr_language(transcript)) : NULL;
    vocaphone_tinyasr_transcript_free(transcript);
    if (language) {
        jclass element = (*jni)->FindClass(jni, "[B");
        if (element) result = (*jni)->NewObjectArray(jni, 2, element, NULL);
    }
    if (result) {
        (*jni)->SetObjectArrayElement(jni, result, 0, text);
        (*jni)->SetObjectArrayElement(jni, result, 1, language);
    }
    return result;
}

JNIEXPORT void JNICALL
Java_com_vocahq_vocaphone_local_TinyAsrEngine_nativeRelease(JNIEnv *jni, jclass type, jlong handle) {
    (void) jni;
    (void) type;
    vocaphone_tinyasr_destroy((VocaPhoneTinyAsr *) (intptr_t) handle);
}
