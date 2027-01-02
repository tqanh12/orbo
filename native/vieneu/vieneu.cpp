#include "vieneu.h"
#include "sea_g2p.h"
#include "onnxruntime_c_api.h"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <map>
#include <memory>
#include <random>
#include <sstream>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

#include "unicat.inc"

namespace {

// ---- model constants (config.json of VieNeu-TTS-v3-Turbo) ----
constexpr int NVQ = 16, HID = 768, NL = 12, NKV = 4, HD = 64, NHLOC = 8, HDLOC = 96;
constexpr int AUDIO_PAD = 1024, TPS = 3, TPE = 4, SGS = 5, EOS = 6, REF_SLOT = 7, STYLE = 16, TEXT_V = 419, AUDIO_V = 1024;
constexpr int DECODE_WINDOW = 25;
constexpr int REP_WINDOW = 64;

double now() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

// ---- ONNX Runtime (C API) helpers ----
const OrtApi *api = nullptr;

#define CK(x) do { OrtStatus *s_ = (x); if (s_) { std::string m_ = api->GetErrorMessage(s_); api->ReleaseStatus(s_); throw std::runtime_error(std::string(#x) + ": " + m_); } } while (0)

struct Val {
  OrtValue *v = nullptr;
  Val() {}
  explicit Val(OrtValue *p) : v(p) {}
  Val(const Val &) = delete;
  Val &operator=(const Val &) = delete;
  Val(Val &&o) noexcept : v(o.v) { o.v = nullptr; }
  Val &operator=(Val &&o) noexcept { if (this != &o) { reset(); v = o.v; o.v = nullptr; } return *this; }
  ~Val() { reset(); }
  void reset() { if (v) { api->ReleaseValue(v); v = nullptr; } }
};

struct Session {
  OrtSession *s = nullptr;
  std::vector<std::string> in, out;
  std::vector<ONNXTensorElementDataType> in_type;
  std::vector<std::vector<int64_t>> in_shape;
  ~Session() { if (s) api->ReleaseSession(s); }
};

OrtAllocator *alloc() { static OrtAllocator *a = nullptr; if (!a) CK(api->GetAllocatorWithDefaultOptions(&a)); return a; }

Val tensor(ONNXTensorElementDataType t, const std::vector<int64_t> &shape, const void *data, size_t bytes) {
  OrtValue *v = nullptr;
  CK(api->CreateTensorAsOrtValue(alloc(), shape.data(), shape.size(), t, &v));
  Val r(v);
  if (bytes) { void *p = nullptr; CK(api->GetTensorMutableData(v, &p)); std::memcpy(p, data, bytes); }
  return r;
}
Val tensor_f32(const std::vector<int64_t> &shape, const float *d, size_t n) { return tensor(ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, shape, d, n * 4); }
Val tensor_i64(const std::vector<int64_t> &shape, const int64_t *d, size_t n) { return tensor(ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64, shape, d, n * 8); }
Val tensor_i32(const std::vector<int64_t> &shape, const int32_t *d, size_t n) { return tensor(ONNX_TENSOR_ELEMENT_DATA_TYPE_INT32, shape, d, n * 4); }

float *fdata(const Val &v) { void *p = nullptr; CK(api->GetTensorMutableData(v.v, &p)); return (float *)p; }
int32_t *idata(const Val &v) { void *p = nullptr; CK(api->GetTensorMutableData(v.v, &p)); return (int32_t *)p; }
std::vector<int64_t> shape_of(const Val &v) {
  OrtTensorTypeAndShapeInfo *info = nullptr;
  CK(api->GetTensorTypeAndShape(v.v, &info));
  size_t n = 0; CK(api->GetDimensionsCount(info, &n));
  std::vector<int64_t> d(n); CK(api->GetDimensions(info, d.data(), n));
  api->ReleaseTensorTypeAndShapeInfo(info);
  return d;
}

std::unique_ptr<Session> open_session(OrtEnv *env, OrtSessionOptions *so, const std::string &path) {
  auto s = std::make_unique<Session>();
  CK(api->CreateSession(env, path.c_str(), so, &s->s));
  size_t n = 0;
  CK(api->SessionGetInputCount(s->s, &n));
  for (size_t i = 0; i < n; i++) {
    char *nm = nullptr; CK(api->SessionGetInputName(s->s, i, alloc(), &nm)); s->in.push_back(nm); CK(api->AllocatorFree(alloc(), nm));
    OrtTypeInfo *ti = nullptr; CK(api->SessionGetInputTypeInfo(s->s, i, &ti));
    const OrtTensorTypeAndShapeInfo *tinfo = nullptr; CK(api->CastTypeInfoToTensorInfo(ti, &tinfo));
    ONNXTensorElementDataType t; CK(api->GetTensorElementType(tinfo, &t)); s->in_type.push_back(t);
    size_t nd = 0; CK(api->GetDimensionsCount(tinfo, &nd));
    std::vector<int64_t> d(nd); CK(api->GetDimensions(tinfo, d.data(), nd)); s->in_shape.push_back(d);
    api->ReleaseTypeInfo(ti);
  }
  CK(api->SessionGetOutputCount(s->s, &n));
  for (size_t i = 0; i < n; i++) {
    char *nm = nullptr; CK(api->SessionGetOutputName(s->s, i, alloc(), &nm)); s->out.push_back(nm); CK(api->AllocatorFree(alloc(), nm));
  }
  return s;
}

std::vector<Val> run(Session &s, const std::vector<std::pair<std::string, const Val *>> &in, const std::vector<std::string> &out_names) {
  std::vector<const char *> inn, outn; std::vector<const OrtValue *> inv;
  for (auto &p : in) { inn.push_back(p.first.c_str()); inv.push_back(p.second->v); }
  for (auto &o : out_names) outn.push_back(o.c_str());
  std::vector<OrtValue *> ov(out_names.size(), nullptr);
  CK(api->Run(s.s, nullptr, inn.data(), inv.data(), inn.size(), outn.data(), outn.size(), ov.data()));
  std::vector<Val> r; for (auto *p : ov) r.emplace_back(p);
  return r;
}

// ---- tokenizer: byte-level BPE with the Qwen-style pre-tokenizer, written out by hand (no regex lib with \p{L}) ----
int cls(uint32_t cp) {   // 1 letter, 2 number, 3 whitespace, 0 other
  if (cp < sizeof(kUniCat) - 1) return kUniCat[cp] - '0';
  if ((cp >= 0x3400 && cp <= 0x9fff) || (cp >= 0xac00 && cp <= 0xd7a3)) return 1;
  return 0;
}

struct Tok {
  int byte2id[256];
  std::unordered_map<uint64_t, std::pair<int, int>> merges;   // (a<<32|b) -> (rank, merged id)
  bool load(const std::string &path) {
    std::ifstream f(path);
    if (!f) return false;
    std::string line; int rank = 0;
    while (std::getline(f, line)) {
      std::istringstream ss(line); char k; ss >> k;
      if (k == 'B') { int b, id; ss >> b >> id; byte2id[b] = id; }
      else if (k == 'M') { int a, b, m; ss >> a >> b >> m; merges[((uint64_t)a << 32) | (uint32_t)b] = {rank++, m}; }
    }
    return true;
  }
  void bpe(const unsigned char *p, size_t n, std::vector<int> &out) const {
    std::vector<int> ids(n);
    for (size_t i = 0; i < n; i++) ids[i] = byte2id[p[i]];
    while (ids.size() > 1) {
      int best = 1 << 30; size_t at = 0; int mid = 0;
      for (size_t i = 0; i + 1 < ids.size(); i++) {
        auto it = merges.find(((uint64_t)ids[i] << 32) | (uint32_t)ids[i + 1]);
        if (it != merges.end() && it->second.first < best) { best = it->second.first; at = i; mid = it->second.second; }
      }
      if (best == 1 << 30) break;
      ids[at] = mid; ids.erase(ids.begin() + at + 1);
    }
    out.insert(out.end(), ids.begin(), ids.end());
  }
  std::vector<int> encode(const std::string &s) const {
    // UTF-8 -> code points with byte offsets
    std::vector<uint32_t> cp; std::vector<size_t> off;
    for (size_t i = 0; i < s.size();) {
      unsigned char c = s[i]; uint32_t v; int len;
      if (c < 0x80) { v = c; len = 1; } else if ((c >> 5) == 6) { v = c & 0x1f; len = 2; } else if ((c >> 4) == 14) { v = c & 0x0f; len = 3; } else { v = c & 0x07; len = 4; }
      for (int k = 1; k < len && i + k < s.size(); k++) v = (v << 6) | (s[i + k] & 0x3f);
      cp.push_back(v); off.push_back(i); i += len;
    }
    off.push_back(s.size());
    size_t n = cp.size();
    std::vector<int> out;
    auto span = [&](size_t a, size_t b) { bpe((const unsigned char *)s.data() + off[a], off[b] - off[a], out); };
    auto isnl = [&](uint32_t c) { return c == '\r' || c == '\n'; };
    auto lower = [&](uint32_t c) { return (c >= 'A' && c <= 'Z') ? c + 32 : c; };
    size_t i = 0;
    while (i < n) {
      // 1. contractions 's 't 're 've 'm 'll 'd (case-insensitive)
      if (cp[i] == '\'' && i + 1 < n) {
        uint32_t a = lower(cp[i + 1]);
        if (a == 's' || a == 't' || a == 'm' || a == 'd') { span(i, i + 2); i += 2; continue; }
        if (i + 2 < n) {
          uint32_t b = lower(cp[i + 2]);
          if ((a == 'r' && b == 'e') || (a == 'v' && b == 'e') || (a == 'l' && b == 'l')) { span(i, i + 3); i += 3; continue; }
        }
      }
      int c = cls(cp[i]);
      // 2. [^\r\n\p{L}\p{N}]?\p{L}+
      if (!isnl(cp[i]) && c != 1 && c != 2 && i + 1 < n && cls(cp[i + 1]) == 1) {
        size_t j = i + 1; while (j < n && cls(cp[j]) == 1) j++;
        span(i, j); i = j; continue;
      }
      if (c == 1) { size_t j = i; while (j < n && cls(cp[j]) == 1) j++; span(i, j); i = j; continue; }
      // 3. \p{N}
      if (c == 2) { span(i, i + 1); i++; continue; }
      // 4.  ?[^\s\p{L}\p{N}]+[\r\n]*
      {
        size_t j = i; if (cp[j] == ' ') j++;
        size_t k = j; while (k < n && cls(cp[k]) == 0) k++;
        if (k > j) { while (k < n && isnl(cp[k])) k++; span(i, k); i = k; continue; }
      }
      // whitespace run
      size_t j = i; while (j < n && cls(cp[j]) == 3) j++;
      // 5. \s*[\r\n]+  (ends at the last newline of the run)
      { size_t last = 0; bool has = false; for (size_t k = i; k < j; k++) if (isnl(cp[k])) { last = k; has = true; }
        if (has) { span(i, last + 1); i = last + 1; continue; } }
      // 6. \s+(?!\S)
      if (j == n) { span(i, j); i = j; continue; }
      if (j - i > 1) { span(i, j - 1); i = j - 1; continue; }
      // 7. \s+
      span(i, j); i = j;
    }
    return out;
  }
};

// ---- sampling ----
struct ChannelHist {
  std::deque<int> order; std::unordered_map<int, int> cnt;
  void add(int c) {
    cnt[c]++; order.push_back(c);
    if ((int)order.size() > REP_WINDOW) { int o = order.front(); order.pop_front(); if (--cnt[o] <= 0) cnt.erase(o); }
  }
};

struct Voice { std::vector<int32_t> ref; int frames = 0; std::vector<float> anchor; };

}  // namespace

struct VnEngine {
  OrtEnv *env = nullptr;
  OrtSessionOptions *so = nullptr;
  std::unique_ptr<Session> pre, dec, ac, codec;
  std::vector<float> text_emb, audio_emb, xw, xb, lnw, lnb;
  float eps = 1e-5f;
  Tok tok;
  sea_g2p *g2p = nullptr;
  std::string dir;
  std::map<std::string, Voice> voices;
  std::mt19937 rng{12345};
  double t_g2p = 0, t_frames = 0, t_codec = 0; int n_frames = 0;

  ~VnEngine() {
    pre.reset(); dec.reset(); ac.reset(); codec.reset();
    if (so) api->ReleaseSessionOptions(so);
    if (env) api->ReleaseEnv(env);
    if (g2p) sea_g2p_close(g2p);
  }

  static std::vector<float> read_floats(std::ifstream &f, size_t n) {
    std::vector<float> v(n); f.read((char *)v.data(), n * 4);
    if (!f) throw std::runtime_error("heads.bin is too short");
    return v;
  }

  void open(const std::string &d, int threads) {
    dir = d;
    api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (!api) throw std::runtime_error("onnxruntime is older than the headers this was built with");
    CK(api->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "vieneu", &env));
    CK(api->CreateSessionOptions(&so));
    CK(api->SetIntraOpNumThreads(so, threads > 0 ? threads : 4));
    CK(api->SetInterOpNumThreads(so, 1));
    CK(api->SetSessionGraphOptimizationLevel(so, ORT_ENABLE_ALL));
    CK(api->AddSessionConfigEntry(so, "session.intra_op.allow_spinning", "0"));
    std::ifstream f(d + "/heads.bin", std::ios::binary);
    if (!f) throw std::runtime_error("heads.bin missing");
    text_emb = read_floats(f, (size_t)TEXT_V * HID);
    audio_emb = read_floats(f, (size_t)NVQ * AUDIO_V * HID);
    xw = read_floats(f, (size_t)HID * 192);
    xb = read_floats(f, HID); lnw = read_floats(f, HID); lnb = read_floats(f, HID);
    eps = read_floats(f, 1)[0];
    if (!tok.load(d + "/tok.txt")) throw std::runtime_error("tok.txt missing");
    g2p = sea_g2p_open((d + "/sea_g2p.bin").c_str());
    if (!g2p) { const char *e = sea_g2p_last_error(); throw std::runtime_error(std::string("sea_g2p: ") + (e ? e : "open failed")); }
    pre = open_session(env, so, d + "/vieneu_prefill.onnx");
    dec = open_session(env, so, d + "/vieneu_decode_step.onnx");
    ac = open_session(env, so, d + "/vieneu_acoustic_cached.onnx");
    codec = open_session(env, so, d + "/moss_audio_tokenizer_decode_step.onnx");
  }

  const float *aemb(int ch, int code) const { return &audio_emb[((size_t)ch * AUDIO_V + code) * HID]; }
  const float *temb(int id) const { return &text_emb[(size_t)id * HID]; }

  Voice &voice(const std::string &id) {
    auto it = voices.find(id);
    if (it != voices.end()) return it->second;
    Voice v;
    std::ifstream rc(dir + "/voices/" + id + "/ref_codes.txt");
    if (!rc) throw std::runtime_error("voice not found: " + id);
    std::string line;
    while (std::getline(rc, line)) {
      std::istringstream ss(line); int x, n = 0; std::vector<int> row;
      while (ss >> x) row.push_back(x);
      if ((int)row.size() != NVQ) continue;
      for (int x2 : row) v.ref.push_back(x2);
      v.frames++; (void)n;
    }
    std::ifstream se(dir + "/voices/" + id + "/speaker.emb.txt");
    std::string all((std::istreambuf_iterator<char>(se)), std::istreambuf_iterator<char>());
    std::vector<float> spk;
    { std::string cur; for (char c : all + ",") { if (c == ',' || c == ' ' || c == '\n') { if (!cur.empty()) { spk.push_back(std::stof(cur)); cur.clear(); } } else cur += c; } }
    if (spk.size() != 192) throw std::runtime_error("speaker.emb.txt must have 192 values");
    // xvec_proj: Linear(192 -> 768) + LayerNorm
    std::vector<float> y(HID);
    for (int j = 0; j < HID; j++) { double s = xb[j]; for (int k = 0; k < 192; k++) s += (double)spk[k] * xw[(size_t)j * 192 + k]; y[j] = (float)s; }
    double mean = 0; for (float a : y) mean += a; mean /= HID;
    double var = 0; for (float a : y) var += (a - mean) * (a - mean); var /= HID;
    v.anchor.resize(HID);
    for (int j = 0; j < HID; j++) v.anchor[j] = (float)((y[j] - mean) / std::sqrt(var + eps) * lnw[j] + lnb[j]);
    return voices.emplace(id, std::move(v)).first->second;
  }

  // row = text id + up to NVQ codes (AUDIO_PAD = none); returns the embedding in out[HID]
  void embed_row(int text_id, const int *codes, const std::vector<float> &anchor, float *out) const {
    const float *t = temb(text_id);
    for (int j = 0; j < HID; j++) out[j] = t[j] + anchor[j];
    if (codes) for (int ch = 0; ch < NVQ; ch++) { if (codes[ch] == AUDIO_PAD) continue; const float *a = aemb(ch, codes[ch]); for (int j = 0; j < HID; j++) out[j] += a[j]; }
  }

  int sample(const float *vec, int ch, const ChannelHist *hist, bool greedy) {
    std::vector<float> lg(AUDIO_V);
    for (int v = 0; v < AUDIO_V; v++) { const float *a = aemb(ch, v); float s = 0; for (int j = 0; j < HID; j++) s += vec[j] * a[j]; lg[v] = s; }
    const float rp = 1.2f;
    if (hist) for (auto &kv : hist->cnt) { float x = lg[kv.first]; lg[kv.first] = x < 0 ? x * rp : x / rp; }
    if (greedy) return (int)(std::max_element(lg.begin(), lg.end()) - lg.begin());
    const float temp = 0.8f; const int top_k = 25; const float top_p = 0.95f;
    for (auto &x : lg) x /= temp;
    std::vector<int> idx(AUDIO_V); for (int i = 0; i < AUDIO_V; i++) idx[i] = i;
    std::partial_sort(idx.begin(), idx.begin() + top_k, idx.end(), [&](int a, int b) { return lg[a] > lg[b]; });
    idx.resize(top_k);
    float mx = lg[idx[0]]; std::vector<double> p(top_k); double sum = 0;
    for (int i = 0; i < top_k; i++) { p[i] = std::exp((double)lg[idx[i]] - mx); sum += p[i]; }
    for (auto &x : p) x /= sum;
    double cum = 0, tot = 0;
    for (int i = 0; i < top_k; i++) { bool keep = (cum < top_p); cum += p[i]; if (!keep) p[i] = 0; tot += p[i]; }
    std::uniform_real_distribution<double> u(0, tot); double r = u(rng), acc = 0;
    for (int i = 0; i < top_k; i++) { acc += p[i]; if (r <= acc && p[i] > 0) return idx[i]; }
    return idx[0];
  }

  // one acoustic frame from the backbone's last hidden state h[HID]; returns eos
  bool acoustic_frame(const float *h, ChannelHist *hist, bool greedy, int *codes) {
    std::vector<float> tok2(2 * HID);
    std::memcpy(tok2.data(), h, HID * 4);
    std::memcpy(tok2.data() + HID, temb(SGS), HID * 4);
    int64_t pos2[2] = {0, 1};
    Val tokv = tensor_f32({1, 2, HID}, tok2.data(), tok2.size());
    Val posv = tensor_i64({1, 2}, pos2, 2);
    Val pk = tensor_f32({1, NHLOC, 0, HDLOC}, nullptr, 0), pv = tensor_f32({1, NHLOC, 0, HDLOC}, nullptr, 0);
    auto out = run(*ac, {{"token_emb", &tokv}, {"position_ids", &posv}, {"past_k_0", &pk}, {"past_v_0", &pv}}, {"hidden", "present_k_0", "present_v_0"});
    const float *hid = fdata(out[0]);
    std::vector<float> slot0(hid, hid + HID);
    codes[0] = sample(hid + HID, 0, hist ? &hist[0] : nullptr, greedy);
    if (hist) hist[0].add(codes[0]);
    Val k = std::move(out[1]), v = std::move(out[2]);
    for (int ch = 1; ch < NVQ; ch++) {
      Val e = tensor_f32({1, 1, HID}, aemb(ch - 1, codes[ch - 1]), HID);
      int64_t p1 = ch + 1; Val pos = tensor_i64({1, 1}, &p1, 1);
      auto o = run(*ac, {{"token_emb", &e}, {"position_ids", &pos}, {"past_k_0", &k}, {"past_v_0", &v}}, {"hidden", "present_k_0", "present_v_0"});
      codes[ch] = sample(fdata(o[0]), ch, hist ? &hist[ch] : nullptr, greedy);
      if (hist) hist[ch].add(codes[ch]);
      k = std::move(o[1]); v = std::move(o[2]);
    }
    // end-of-speech: argmax of slot0 . text_emb^T
    int best = 0; float bv = -1e30f;
    for (int t = 0; t < TEXT_V; t++) { const float *a = temb(t); float s = 0; for (int j = 0; j < HID; j++) s += slot0[j] * a[j]; if (s > bv) { bv = s; best = t; } }
    return best == EOS;
  }

  std::vector<float> decode_codec(const std::vector<int32_t> &frames, int nf) {
    // streaming decoder state, shapes taken from the graph itself; cached positions start at -1
    std::map<std::string, Val> state;
    for (size_t i = 0; i < codec->in.size(); i++) {
      const std::string &n = codec->in[i];
      if (n == "audio_codes" || n == "audio_code_lengths") continue;
      size_t cnt = 1; std::vector<int64_t> shp = codec->in_shape[i];
      for (auto d : shp) cnt *= (size_t)d;
      if (codec->in_type[i] == ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT) { std::vector<float> z(cnt, 0.f); state.emplace(n, tensor_f32(shp, z.data(), cnt)); }
      else { std::vector<int32_t> z(cnt, n.find("cached_positions") != std::string::npos ? -1 : 0); state.emplace(n, tensor_i32(shp, z.data(), cnt)); }
    }
    std::vector<float> wav;
    for (int s = 0; s < nf; s += DECODE_WINDOW) {
      int K = std::min(DECODE_WINDOW, nf - s);
      Val codes = tensor_i32({1, K, NVQ}, frames.data() + (size_t)s * NVQ, (size_t)K * NVQ);
      int32_t kl = K; Val lens = tensor_i32({1}, &kl, 1);
      std::vector<std::pair<std::string, const Val *>> in = {{"audio_codes", &codes}, {"audio_code_lengths", &lens}};
      for (auto &kv : state) in.push_back({kv.first, &kv.second});
      auto out = run(*codec, in, codec->out);
      for (size_t i = 0; i < codec->out.size(); i++) {
        const std::string &on = codec->out[i];
        if (on == "audio" || on == "audio_lengths") continue;
        std::string inn = on; size_t p = inn.find("_out"); if (p != std::string::npos) inn.erase(p, 4);
        state[inn] = std::move(out[i]);
      }
      auto sh = shape_of(out[0]);   // (1, C, L)
      int C = (int)sh[1]; int L = (int)sh[2];
      int len = std::min(L, (int)idata(out[1])[0]);
      const float *a = fdata(out[0]);
      for (int t = 0; t < len; t++) { float m = 0; for (int c = 0; c < C; c++) m += a[(size_t)c * L + t]; wav.push_back(m / C); }
    }
    return wav;
  }

  std::vector<float> synth(const std::string &text, const std::string &voice_id, bool greedy) {
    double t0 = now();
    char *ph = sea_g2p_phonemize(g2p, text.c_str(), 1);
    if (!ph) { const char *e = sea_g2p_last_error(); throw std::runtime_error(std::string("phonemize: ") + (e ? e : "failed")); }
    std::string phon = ph; sea_g2p_string_free(ph);
    t_g2p = now() - t0;
    if (phon.empty()) return {};
    Voice &vo = voice(voice_id);
    std::vector<int> ids = tok.encode(phon);
    std::vector<int> text_ids; text_ids.push_back(STYLE); text_ids.push_back(TPS); text_ids.insert(text_ids.end(), ids.begin(), ids.end()); text_ids.push_back(TPE);
    int Tt = (int)text_ids.size(), T = Tt + vo.frames;
    std::vector<float> emb((size_t)T * HID);
    for (int i = 0; i < Tt; i++) embed_row(text_ids[i], nullptr, vo.anchor, &emb[(size_t)i * HID]);
    for (int i = 0; i < vo.frames; i++) embed_row(REF_SLOT, &vo.ref[(size_t)i * NVQ], vo.anchor, &emb[(size_t)(Tt + i) * HID]);
    int cps = 0; for (unsigned char c : phon) if ((c & 0xC0) != 0x80) cps++;
    int max_frames = std::min(300, 24 + (int)std::ceil(2.0 * cps));

    double t1 = now();
    Val pe = tensor_f32({1, T, HID}, emb.data(), emb.size());
    std::vector<std::string> onames = {"hidden"};
    for (int i = 0; i < NL; i++) onames.push_back("present_k_" + std::to_string(i));
    for (int i = 0; i < NL; i++) onames.push_back("present_v_" + std::to_string(i));
    auto pr = run(*pre, {{"inputs_embeds", &pe}}, onames);
    std::vector<Val> pk, pv;
    for (int i = 0; i < NL; i++) pk.push_back(std::move(pr[1 + i]));
    for (int i = 0; i < NL; i++) pv.push_back(std::move(pr[1 + NL + i]));
    std::vector<float> h(HID);
    { std::memcpy(h.data(), fdata(pr[0]) + (size_t)(T - 1) * HID, HID * 4); }
    if (std::getenv("VN_DEBUG")) {
      double se = 0; for (float x : emb) se += x;
      std::fprintf(stderr, "T=%d ntext=%d emb_sum=%.4f emb[0..2]=%.5f %.5f %.5f anchor[0..2]=%.5f %.5f %.5f h[0..2]=%.5f %.5f %.5f hidshape=%lld,%lld,%lld\n", T, Tt, se, emb[0], emb[1], emb[2], vo.anchor[0], vo.anchor[1], vo.anchor[2], h[0], h[1], h[2], (long long)shape_of(pr[0])[0], (long long)shape_of(pr[0])[1], (long long)shape_of(pr[0])[2]);
    }
    std::vector<ChannelHist> hist(NVQ);
    std::vector<int32_t> frames;
    int nf = 0;
    for (int t = 0; t < max_frames; t++) {
      int codes[NVQ];
      bool eos = acoustic_frame(h.data(), hist.data(), greedy, codes);
      for (int c = 0; c < NVQ; c++) frames.push_back(codes[c]);
      if (std::getenv("VN_DEBUG")) { for (int c = 0; c < NVQ; c++) std::fprintf(stderr, "%d ", codes[c]); std::fprintf(stderr, "| eos=%d\n", (int)eos); }
      nf++;
      if (eos) break;
      std::vector<float> se(HID);
      embed_row(SGS, codes, vo.anchor, se.data());
      Val sev = tensor_f32({1, 1, HID}, se.data(), HID);
      int64_t pos = T + t; Val posv = tensor_i64({1, 1}, &pos, 1);
      std::vector<std::pair<std::string, const Val *>> in = {{"inputs_embeds", &sev}, {"position_ids", &posv}};
      for (int i = 0; i < NL; i++) in.push_back({"past_k_" + std::to_string(i), &pk[i]});
      for (int i = 0; i < NL; i++) in.push_back({"past_v_" + std::to_string(i), &pv[i]});
      auto out = run(*dec, in, onames);
      std::memcpy(h.data(), fdata(out[0]), HID * 4);
      for (int i = 0; i < NL; i++) { pk[i] = std::move(out[1 + i]); pv[i] = std::move(out[1 + NL + i]); }
    }
    t_frames = now() - t1; n_frames = nf;
    if (nf == 0) return {};
    double t2 = now();
    auto wav = decode_codec(frames, nf);
    t_codec = now() - t2;
    return wav;
  }
};

static void seterr(char *err, int n, const std::string &m) { if (err && n > 0) { std::snprintf(err, n, "%s", m.c_str()); } }

extern "C" {
VnEngine *vn_open(const char *dir, int threads, char *err, int errlen) {
  try { auto *e = new VnEngine(); try { e->open(dir, threads); } catch (...) { delete e; throw; } return e; }
  catch (const std::exception &x) { seterr(err, errlen, x.what()); return nullptr; }
}
void vn_close(VnEngine *e) { delete e; }
int vn_synth(VnEngine *e, const char *text, const char *voice_id, int greedy, float **out, char *err, int errlen) {
  try {
    auto w = e->synth(text, voice_id, greedy != 0);
    *out = nullptr;
    if (w.empty()) return 0;
    *out = (float *)std::malloc(w.size() * 4);
    std::memcpy(*out, w.data(), w.size() * 4);
    return (int)w.size();
  } catch (const std::exception &x) { seterr(err, errlen, x.what()); return 0; }
}
void vn_free(void *p) { std::free(p); }
int vn_tokenize(VnEngine *e, const char *ph, int *ids, int max_ids) {
  auto v = e->tok.encode(ph); int n = std::min((int)v.size(), max_ids);
  for (int i = 0; i < n; i++) ids[i] = v[i];
  return (int)v.size();
}
void vn_last_timing(VnEngine *e, double *g2p, double *frames, double *codec, int *n_frames) { *g2p = e->t_g2p; *frames = e->t_frames; *codec = e->t_codec; *n_frames = e->n_frames; }
}
