/* VieNeu-TTS v3 Turbo, offline: text -> 48 kHz mono float samples. C ABI for Swift (and the Linux test). Apache-2.0 model, see docs/APP_SPEC.md 6.16.
 * Pipeline mirrors vieneu/_v3_turbo_engine/onnx_runtime_lite.py: sea-g2p phonemes -> byte-level BPE -> prefill + decode_step (12 layers)
 * -> acoustic frame (16 codebooks) -> MOSS streaming codec. Files expected in `dir`:
 *   sea_g2p.bin heads.bin tok.txt  vieneu_prefill.onnx vieneu_decode_step.onnx vieneu_acoustic_cached.onnx (+ vieneu_backbone_shared.data)
 *   moss_audio_tokenizer_decode_step.onnx (+ moss_audio_tokenizer_decode_shared.data)   voices/<id>/ref_codes.txt + speaker.emb.txt */
#ifndef VIENEU_H
#define VIENEU_H
#ifdef __cplusplus
extern "C" {
#endif
typedef struct VnEngine VnEngine;
/* threads <= 0: 4. Returns NULL and fills err on failure. */
VnEngine *vn_open(const char *dir, int threads, char *err, int errlen);
void vn_close(VnEngine *e);
/* One chunk of text (a subtitle line). greedy != 0: deterministic (tests). Returns the sample count (0 = failure, see err);
 * *out is malloc'ed, free it with vn_free. */
int vn_synth(VnEngine *e, const char *text_utf8, const char *voice_id, int greedy, float **out, char *err, int errlen);
void vn_free(void *p);
/* diagnostics for tests */
int vn_tokenize(VnEngine *e, const char *phonemes_utf8, int *ids, int max_ids);
/* Seconds spent in the last vn_synth: phonemes, model frames, codec. */
void vn_last_timing(VnEngine *e, double *g2p, double *frames, double *codec, int *n_frames);
#ifdef __cplusplus
}
#endif
#endif
