// Usage: run in Contents/Resources with the app's mono PCM16 WAV on stdin.
// Only the transcription goes to stdout. Never write audio or transcripts to disk.
#include <stdio.h>
#include <stdlib.h>
#include <float.h>
#include <stdint.h>
#include <string.h>
#include "c-api.h"

static int segment_end(const float *audio, int from, int total) {
    const int rate = 16000;
    if (total - from <= 25 * rate) return total;
    // Split lengthy speech at the quietest 150 ms between seconds 16 and 24.
    double best = DBL_MAX;
    int cut = from + 20 * rate;
    for (int i = from + 16 * rate; i < from + 24 * rate; i += 400) {
        double power = 0;
        for (int j = i; j < i + 2400; ++j) power += audio[j] * audio[j];
        if (power <= best) { best = power; cut = i + 1200; }
    }
    return cut;
}

int main(int argc, char **argv) {
    if (argc != 4 && argc != 5) return 8;
    int check = argc == 5 && !strcmp(argv[4],"--check");
    const size_t capacity = 32000 * 304 + 44;
    char *data = malloc(capacity);
    if (!data) return 1;
    size_t size = fread(data,1,capacity,stdin);
    if (size < 44 || size == capacity || ferror(stdin)) { free(data); return 2; }
    const SherpaOnnxWave *wave = SherpaOnnxReadWaveFromBinaryData(data,(int32_t)size);
    free(data);
    if (!wave) return 3;
    if (wave->sample_rate != 16000 || wave->num_samples < 2400) { SherpaOnnxFreeWave(wave); return 4; }
    SherpaOnnxOfflineRecognizerConfig config = {0};
    config.feat_config.sample_rate = 16000;
    config.feat_config.feature_dim = 80;
    if (!strcmp(argv[1],"SenseVoice")) {
        config.model_config.sense_voice.model = argv[2];
        config.model_config.sense_voice.language = "zh";
        config.model_config.sense_voice.use_itn = 1;
    } else if (!strcmp(argv[1],"Paraformer")) {
        config.model_config.paraformer.model = argv[2];
    } else { SherpaOnnxFreeWave(wave); return 8; }
    config.model_config.tokens = argv[3];
    config.model_config.num_threads = 4;
    config.model_config.provider = "cpu";
    config.decoding_method = "greedy_search";
    const SherpaOnnxOfflineRecognizer *recognizer = SherpaOnnxCreateOfflineRecognizer(&config);
    if (!recognizer) { SherpaOnnxFreeWave(wave); return 5; }
    int status = 0;
    for (int start = 0; start < wave->num_samples;) {
        int end = segment_end(wave->samples,start,wave->num_samples);
        const SherpaOnnxOfflineStream *stream = SherpaOnnxCreateOfflineStream(recognizer);
        if (!stream) { status = 6; break; }
        SherpaOnnxAcceptWaveformOffline(stream,16000,wave->samples+start,end-start);
        SherpaOnnxDecodeOfflineStream(recognizer,stream);
        const SherpaOnnxOfflineRecognizerResult *result = SherpaOnnxGetOfflineStreamResult(stream);
        if (check && result) { puts("OK"); }
        else if (result && result->text && result->text[0]) {
            puts(result->text);
        } else {
            // An empty segment containing sound must not silently drop part of the sentence.
            int signal = 0;
            for (int i=start; i<end; ++i) if (wave->samples[i] > .004f || wave->samples[i] < -.004f) signal++;
            if (!result || signal > 320) status = 7;
        }
        if (result) SherpaOnnxDestroyOfflineRecognizerResult(result);
        SherpaOnnxDestroyOfflineStream(stream);
        if (status != 0) break;
        start = end;
    }
    SherpaOnnxDestroyOfflineRecognizer(recognizer);
    SherpaOnnxFreeWave(wave);
    return status;
}
