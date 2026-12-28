"""语音识别。只认中文和英文，比 mlx_whisper.transcribe 快一倍左右：声音只编码一次，判断语言和转成文字共用。"""
import ctypes, re
import mlx.core as mx
import numpy as np
from huggingface_hub import snapshot_download
from mlx_whisper import decoding
from mlx_whisper.audio import N_FRAMES, N_SAMPLES, SAMPLE_RATE, log_mel_spectrogram, pad_or_trim
from mlx_whisper.load_models import load_model
from mlx_whisper.tokenizer import get_tokenizer

ZH = "以下是普通话的对话，用简体中文，带标点。"
_features = decoding.DecodingTask._get_audio_features
decoding.DecodingTask._get_audio_features = lambda self, x: x if x.shape[-1] == self.model.dims.n_audio_state else _features(self, x)

_cf = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
for _n, _r, _a in (("CFStringCreateWithCString", ctypes.c_void_p, [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_uint32]),
                   ("CFStringCreateMutableCopy", ctypes.c_void_p, [ctypes.c_void_p, ctypes.c_long, ctypes.c_void_p]),
                   ("CFStringTransform", ctypes.c_bool, [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_bool]),
                   ("CFStringGetCString", ctypes.c_bool, [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_long, ctypes.c_uint32]),
                   ("CFRelease", None, [ctypes.c_void_p])):
    _f = getattr(_cf, _n); _f.restype, _f.argtypes = _r, _a
UTF8 = 0x08000100
_hans = _cf.CFStringCreateWithCString(None, b"Hant-Hans", UTF8)


def simplified(text):
    """繁体转简体，用系统自带的转换。"""
    a = _cf.CFStringCreateWithCString(None, text.encode(), UTF8)
    b = _cf.CFStringCreateMutableCopy(None, 0, a)
    out = ctypes.create_string_buffer(len(text.encode()) * 2 + 16)
    ok = _cf.CFStringTransform(b, None, _hans, False) and _cf.CFStringGetCString(b, out, len(out), UTF8)
    _cf.CFRelease(a); _cf.CFRelease(b)
    return out.value.decode() if ok else text


class Heard:
    def __init__(self, parts=(), language="en", sure=False):
        self.parts, self.language, self.sure = list(parts), language, sure    # parts: [(开始秒, 结束秒, 文字)]

    @property
    def text(self):
        return ("" if self.language == "zh" else " ").join(t for _, _, t in self.parts)


class Recognizer:
    def __init__(self, repo, terms=""):
        self.model, self.terms = load_model(snapshot_download(repo), dtype=mx.float16), terms
        self.tok = {l: get_tokenizer(True, num_languages=self.model.num_languages, language=l, task="transcribe") for l in ("en", "zh")}
        t = self.tok["en"]
        code = dict(zip(t.all_language_codes, t.all_language_tokens))
        self.langs = [code["en"], code["zh"]]
        self(np.zeros(SAMPLE_RATE, dtype=np.float32))                        # 预热

    def encode(self, pcm, quick):
        """quick 只看 20 秒的窗口（平时是 30 秒），更快，用在边说边显示。"""
        enc = self.model.encoder
        mel = pad_or_trim(log_mel_spectrogram(pcm, n_mels=self.model.dims.n_mels, padding=N_SAMPLES), N_FRAMES, axis=-2)
        mel = mel.astype(mx.float16)[None]
        if not quick:
            return enc(mel)
        full = enc._positional_embedding
        enc._positional_embedding = full[:1000]
        try:
            return enc(mel[:, :2000])
        finally:
            enc._positional_embedding = full

    def __call__(self, pcm, language=None, quick=False):
        sec = len(pcm) / SAMPLE_RATE
        x = self.encode(pcm, quick and sec < 16)
        if not language:
            p = self.model.logits(mx.array([[self.tok["en"].sot]]), x)[0, 0]
            language = "en" if p[self.langs[0]].item() >= p[self.langs[1]].item() else "zh"
        prompt = " ".join(s for s in (ZH if language == "zh" else "", self.terms) if s) or None
        for temperature in (0.0, 0.4):
            r = decoding.decode(self.model, x, decoding.DecodingOptions(language=language, prompt=prompt, temperature=temperature))
            r = r[0] if isinstance(r, list) else r
            good = r.compression_ratio < 2.4 and r.avg_logprob > -1
            if good:
                break
        if not good or (r.no_speech_prob > 0.6 and r.avg_logprob < -0.5):
            return Heard(language=language)
        parts = []
        for a, t, b in re.findall(r"<\|([\d.]+)\|>(.*?)(?:<\|([\d.]+)\|>|$)", self.tok[language].decode_with_timestamps(r.tokens), re.S):
            a, b, t = float(a), min(float(b or sec), sec), t.strip()
            if b - a < 0.1 or not re.search(r"\w", t) or t.strip("，。") in ZH:   # 听不清时编出来的内容
                continue
            t = re.sub(r"[\ue000-\uf8ff]", "，", t)
            parts.append((a, b, simplified(t) if language == "zh" else t))
        return Heard(parts, language, r.avg_logprob > -0.35)
