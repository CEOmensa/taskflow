// ---------------------------------------------------------------------------
// llama.cpp 的 JNI 桥（v2.19 本地推理，第一版）
//
// 这一层只做四件事：加载、把对话套成模板、逐 token 生成、释放。所有"什么算
// 成功"的判断都留在这里，**不交给上层猜**——上层只能拿到明确的返回码。
//
// ## 为什么固定用这一版 API
//
// llama.cpp 钉在 b12939（提交 0df4073…）。该版本已把批量接口换成
// `llama_batch_ext_*` + `llama_process`，旧的 `llama_batch_get_one` /
// `llama_decode` 虽仍在但标了 deprecated。这里刻意用**新接口**：
// 版本既然钉死，就没有"以后再说"的迁移成本，直接按当前形态写，省掉
// 一层将来一定要改的代码。
//
// ## 线程模型（决定了"不阻塞界面"能不能成立）
//
// - `nativeLoad` / `nativeGenerate` 都在 Kotlin 侧的单线程池里跑，从不占
//   Android 主线程；
// - `nativeStop` 只置一个 `std::atomic<bool>`，从任意线程调用都是安全的，
//   所以界面可以立刻响应"停止"；
// - `nativeUnload` 用 `try_lock`：生成期间拒绝卸载并返回 busy，而不是让
//   上下文在别的线程手上被 free 掉（那会直接 SIGSEGV）。
// ---------------------------------------------------------------------------

#include <jni.h>
#include <android/log.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <new>
#include <string>
#include <vector>

#include "llama.h"

#define LOG_TAG "TFLlm"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

namespace {

// 返回码。与 Kotlin 侧 LocalLlmBridge 的常量必须一致。
enum GenStatus {
    GEN_OK = 0,
    GEN_STOPPED = 1,
    GEN_NOT_LOADED = -1,
    GEN_BUSY = -2,
    GEN_TOKENIZE_FAILED = -3,
    GEN_PROMPT_TOO_LONG = -4,
    GEN_DECODE_FAILED = -5,
    GEN_GRAMMAR_FAILED = -6,
    GEN_INTERNAL = -7,
};

struct Engine {
    llama_model * model = nullptr;
    llama_context * ctx = nullptr;
    const llama_vocab * vocab = nullptr;

    // 生成期间置位；nativeStop 只碰它，不碰别的状态。
    std::atomic<bool> stop{false};
    std::atomic<long long> stop_ms{0};

    // generate 全程持有；unload 用 try_lock，抢不到就返回 busy。
    std::mutex mu;

    int32_t n_ctx = 0;
    int32_t n_batch = 0;
    int32_t n_threads = 0;
};

// 最近一次失败的原因。加载失败时还没有 Engine 可挂，所以放全局。
// 同一时刻只会有一个 load 在跑（Kotlin 侧单线程池），加锁只是为了内存可见性。
std::mutex g_err_mu;
std::string g_last_error;

void set_error(const std::string & msg) {
    std::lock_guard<std::mutex> lock(g_err_mu);
    g_last_error = msg;
}

std::string get_error() {
    std::lock_guard<std::mutex> lock(g_err_mu);
    return g_last_error;
}

Engine * as_engine(jlong handle) {
    return reinterpret_cast<Engine *>(handle);
}

// llama_context_params 的 abort_callback：返回 true 表示"立刻放弃这次 decode"。
// 它让我们能在**一个 token 的推理中途**停下，而不是等这个 token 算完。
bool abort_cb(void * data) {
    auto * e = static_cast<Engine *>(data);
    return e != nullptr && e->stop.load(std::memory_order_relaxed);
}

void backend_init_once() {
    static std::once_flag flag;
    std::call_once(flag, []() {
        llama_backend_init();
        // 不打日志到 std 输出：Android 上 stderr 会进 logcat 的 W 级别，
        // 加载一个 1 GB 模型能刷出几百行，盖住我们自己的日志。
        llama_log_set([](ggml_log_level level, const char * text, void *) {
            // 只转 ERROR：CONT（同一行的续行）会把加载进度条拆成几百行，
            // 把真正的错误挤出 logcat 窗口。
            if (level == GGML_LOG_LEVEL_ERROR) {
                LOGE("%s", text);
            }
        }, nullptr);
    });
}

// 把 n 个 token 提交给解码器，位置从 start_pos 连续排。
// 只让最后一个 token 产出 logits —— 生成阶段只用到它。
int32_t decode_tokens(Engine * e, llama_batch_ext * batch, const llama_token * toks,
                      int32_t n, llama_pos start_pos) {
    llama_batch_ext_clear(batch);
    for (int32_t i = 0; i < n; ++i) {
        const int32_t idx = llama_batch_ext_add_token(batch, 0, toks[i]);
        if (idx < 0) {
            return -100 - idx; // 区分 batch 满 / token 无效，便于定位
        }
        const llama_pos pos = start_pos + i;
        if (!llama_batch_ext_set_pos(batch, idx, &pos)) {
            return -200;
        }
        if (!llama_batch_ext_set_output_logits(batch, idx, i == n - 1)) {
            return -201;
        }
    }
    return llama_process(e->ctx, LLAMA_PROCESS_TYPE_DECODE, batch);
}

// 把一个 token 转成可读文本，写进 out。
bool token_to_text(const llama_vocab * vocab, llama_token id, std::string & out) {
    char buf[512];
    int32_t n = llama_token_to_piece(vocab, id, buf, sizeof(buf), 0, false);
    if (n >= 0) {
        out.assign(buf, static_cast<size_t>(n));
        return true;
    }
    // 负数 = 需要多大缓冲。极少见（单个 token 超 512 字节），但不想因此截断。
    const int32_t need = -n;
    if (need <= 0 || need > (1 << 20)) {
        return false;
    }
    std::vector<char> big(static_cast<size_t>(need) + 8);
    n = llama_token_to_piece(vocab, id, big.data(), static_cast<int32_t>(big.size()), 0, false);
    if (n < 0) {
        return false;
    }
    out.assign(big.data(), static_cast<size_t>(n));
    return true;
}

} // namespace

extern "C" {

JNIEXPORT jstring JNICALL
Java_cn_edu_cumt_taskflow_LocalLlmBridge_nativeLastError(JNIEnv * env, jclass) {
    const std::string msg = get_error();
    return env->NewStringUTF(msg.c_str());
}

// 返回非 0 句柄即成功；0 表示失败，原因用 nativeLastError() 取。
JNIEXPORT jlong JNICALL
Java_cn_edu_cumt_taskflow_LocalLlmBridge_nativeLoad(
        JNIEnv * env, jclass, jstring jpath, jint n_ctx, jint n_threads) {
    backend_init_once();

    if (jpath == nullptr) {
        set_error("没有提供模型路径");
        return 0;
    }
    const char * path_chars = env->GetStringUTFChars(jpath, nullptr);
    if (path_chars == nullptr) {
        set_error("模型路径无法读取");
        return 0;
    }
    const std::string path(path_chars);
    env->ReleaseStringUTFChars(jpath, path_chars);

    auto * e = new (std::nothrow) Engine();
    if (e == nullptr) {
        set_error("内存不足：连引擎结构都分配不出来");
        return 0;
    }

    llama_model_params mp = llama_model_default_params();
    mp.n_gpu_layers = 0;                       // 第一版纯 CPU
    mp.load_mode = LLAMA_LOAD_MODE_AUTO;       // Android 上会走 mmap：
                                               // 权重页可被回收，比全读进堆更抗 OOM
    mp.check_tensors = false;                  // 全量校验 1 GB 张量要几十秒，收益低

    const auto t0 = std::chrono::steady_clock::now();
    e->model = llama_model_load_from_file(path.c_str(), mp);
    const auto t1 = std::chrono::steady_clock::now();
    const long long load_ms =
            std::chrono::duration_cast<std::chrono::milliseconds>(t1 - t0).count();

    if (e->model == nullptr) {
        set_error("模型加载失败：文件不是可用的 GGUF，或该架构不被当前引擎支持，或内存不足");
        delete e;
        return 0;
    }
    e->vocab = llama_model_get_vocab(e->model);

    llama_context_params cp = llama_context_default_params();
    // n_ctx 传 0 表示跟随模型；这里由上层给一个明确值，便于估算 KV 占用。
    cp.n_ctx = static_cast<uint32_t>(n_ctx <= 0 ? 2048 : n_ctx);
    cp.n_batch = 512;   // 提示词一次最多喂 512 token，超过则分批
    cp.n_ubatch = 512;
    cp.n_threads = n_threads;
    cp.n_threads_batch = n_threads;
    cp.abort_callback = abort_cb;
    cp.abort_callback_data = e;

    e->ctx = llama_init_from_model(e->model, cp);
    if (e->ctx == nullptr) {
        // 这一条在手机上最常见的原因就是 KV cache 分配不出来。
        set_error("上下文创建失败：可用内存不足（KV cache 分配不出来）");
        llama_model_free(e->model);
        delete e;
        return 0;
    }

    e->n_ctx = static_cast<int32_t>(llama_n_ctx(e->ctx));
    e->n_batch = static_cast<int32_t>(llama_n_batch(e->ctx));
    e->n_threads = n_threads;

    LOGI("model loaded in %lld ms, n_ctx=%d n_batch=%d threads=%d",
         load_ms, e->n_ctx, e->n_batch, e->n_threads);

    return reinterpret_cast<jlong>(e);
}

JNIEXPORT jint JNICALL
Java_cn_edu_cumt_taskflow_LocalLlmBridge_nativeContextLength(JNIEnv *, jclass, jlong handle) {
    Engine * e = as_engine(handle);
    return e == nullptr ? 0 : e->n_ctx;
}

// 用模型自带的 chat template 把对话拼成提示词。
// 模板从 GGUF 元数据里取；取不到才退回 chatml，并在日志里留痕——
// 套错模板的模型会输出乱码，排查时这条日志是关键。
JNIEXPORT jstring JNICALL
Java_cn_edu_cumt_taskflow_LocalLlmBridge_nativeApplyTemplate(
        JNIEnv * env, jclass, jlong handle, jobjectArray roles, jobjectArray contents,
        jboolean add_assistant) {
    Engine * e = as_engine(handle);
    if (e == nullptr || e->model == nullptr) {
        set_error("引擎未加载");
        return nullptr;
    }
    const jsize n = env->GetArrayLength(roles);
    if (n != env->GetArrayLength(contents)) {
        set_error("角色与内容数量不一致");
        return nullptr;
    }

    std::vector<std::string> role_store(static_cast<size_t>(n));
    std::vector<std::string> text_store(static_cast<size_t>(n));
    std::vector<llama_chat_message> msgs(static_cast<size_t>(n));

    for (jsize i = 0; i < n; ++i) {
        auto get = [&](jobjectArray arr, std::string & dst) -> bool {
            auto s = static_cast<jstring>(env->GetObjectArrayElement(arr, i));
            if (s == nullptr) {
                return false;
            }
            const char * c = env->GetStringUTFChars(s, nullptr);
            if (c != nullptr) {
                dst.assign(c);
                env->ReleaseStringUTFChars(s, c);
            }
            env->DeleteLocalRef(s);
            return true;
        };
        if (!get(roles, role_store[i]) || !get(contents, text_store[i])) {
            set_error("对话内容读取失败");
            return nullptr;
        }
        msgs[i].role = role_store[i].c_str();
        msgs[i].content = text_store[i].c_str();
    }

    const char * tmpl = llama_model_chat_template(e->model, nullptr);
    if (tmpl == nullptr || tmpl[0] == '\0') {
        LOGI("model has no chat template in metadata, falling back to chatml");
        tmpl = "chatml";
    }

    // 先问长度（buf=nullptr 时返回所需字节数），再分配。
    int32_t need = llama_chat_apply_template(tmpl, msgs.data(), msgs.size(),
                                             add_assistant == JNI_TRUE, nullptr, 0);
    if (need < 0) {
        set_error("模型自带的对话模板无法套用");
        return nullptr;
    }
    std::vector<char> buf(static_cast<size_t>(need) + 8, '\0');
    const int32_t got = llama_chat_apply_template(tmpl, msgs.data(), msgs.size(),
                                                 add_assistant == JNI_TRUE,
                                                 buf.data(), static_cast<int32_t>(buf.size()));
    if (got < 0) {
        set_error("对话模板套用失败");
        return nullptr;
    }
    return env->NewStringUTF(std::string(buf.data(), static_cast<size_t>(got)).c_str());
}

// Kotlin serializes this reset with stop and checks the request epoch before
// calling it. nativeGenerate must not reset the flag again: doing so would lose
// a stop received while the chat template is being applied.
JNIEXPORT void JNICALL
Java_cn_edu_cumt_taskflow_LocalLlmBridge_nativePrepare(JNIEnv *, jclass, jlong handle) {
    Engine * e = as_engine(handle);
    if (e != nullptr) {
        e->stop_ms.store(0, std::memory_order_relaxed);
        e->stop.store(false, std::memory_order_relaxed);
    }
}

// 生成。统计量通过 stats 回传：stats[0]=提示词 token 数，
// stats[1]=生成 token 数，stats[2]=耗时毫秒。
JNIEXPORT jint JNICALL
Java_cn_edu_cumt_taskflow_LocalLlmBridge_nativeGenerate(
        JNIEnv * env, jclass, jlong handle, jstring jprompt, jint max_tokens,
        jfloat temperature, jstring jgrammar, jobject sink, jintArray stats) {
    Engine * e = as_engine(handle);
    if (e == nullptr || e->ctx == nullptr) {
        return GEN_NOT_LOADED;
    }

    // 生成期间独占：卸载/二次生成都会被 try_lock 挡在外面。
    std::unique_lock<std::mutex> guard(e->mu, std::try_to_lock);
    if (!guard.owns_lock()) {
        return GEN_BUSY;
    }
    if (e->stop.load(std::memory_order_relaxed)) {
        return GEN_STOPPED;
    }

    if (jprompt == nullptr) {
        return GEN_INTERNAL;
    }
    const char * pchars = env->GetStringUTFChars(jprompt, nullptr);
    if (pchars == nullptr) {
        return GEN_INTERNAL;
    }
    std::string prompt(pchars);
    env->ReleaseStringUTFChars(jprompt, pchars);

    // ---- tokenize -------------------------------------------------------
    int32_t n_tok = llama_tokenize(e->vocab, prompt.c_str(),
                                   static_cast<int32_t>(prompt.size()),
                                   nullptr, 0, true, true);
    if (n_tok == INT32_MIN) {
        return GEN_TOKENIZE_FAILED;
    }
    if (n_tok < 0) {
        n_tok = -n_tok; // 负数表示"需要这么大"
    }
    if (n_tok == 0) {
        return GEN_TOKENIZE_FAILED;
    }
    if (n_tok >= e->n_ctx) {
        // 明确区分"太长"和"解码失败"：上层对这两种要给完全不同的提示。
        return GEN_PROMPT_TOO_LONG;
    }
    std::vector<llama_token> toks(static_cast<size_t>(n_tok) + 8);
    int32_t got = llama_tokenize(e->vocab, prompt.c_str(),
                                 static_cast<int32_t>(prompt.size()),
                                 toks.data(), static_cast<int32_t>(toks.size()), true, true);
    if (got < 0) {
        return GEN_TOKENIZE_FAILED;
    }
    toks.resize(static_cast<size_t>(got));

    // ---- 采样链 ---------------------------------------------------------
    llama_sampler_chain_params sp = llama_sampler_chain_default_params();
    sp.no_perf = true;
    llama_sampler * smpl = llama_sampler_chain_init(sp);
    if (smpl == nullptr) {
        return GEN_INTERNAL;
    }

    if (jgrammar != nullptr) {
        const char * gchars = env->GetStringUTFChars(jgrammar, nullptr);
        std::string grammar = gchars == nullptr ? std::string() : std::string(gchars);
        if (gchars != nullptr) {
            env->ReleaseStringUTFChars(jgrammar, gchars);
        }
        if (!grammar.empty()) {
            // 注意：语法只管"形状"，字段语义仍然要上层校验。这里不承诺合法性。
            llama_sampler * g = llama_sampler_init_grammar(e->vocab, grammar.c_str(), "root");
            if (g == nullptr) {
                llama_sampler_free(smpl);
                return GEN_GRAMMAR_FAILED;
            }
            llama_sampler_chain_add(smpl, g);
        }
    }

    if (temperature <= 0.0f) {
        llama_sampler_chain_add(smpl, llama_sampler_init_greedy());
    } else {
        llama_sampler_chain_add(smpl, llama_sampler_init_top_k(40));
        llama_sampler_chain_add(smpl, llama_sampler_init_temp(temperature));
        llama_sampler_chain_add(smpl, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));
    }

    // ---- 上下文复位 -----------------------------------------------------
    // 每次 generate 都是一次独立请求：不清 KV 的话上一轮的 token 会残留，
    // 表现为"回答串味"。Qwen3.5 是混合架构，recurrent 状态也要一起清。
    llama_memory_clear(llama_get_memory(e->ctx), true);

    llama_batch_ext * batch = llama_batch_ext_init(e->ctx);
    if (batch == nullptr) {
        llama_sampler_free(smpl);
        return GEN_INTERNAL;
    }

    const auto t_start = std::chrono::steady_clock::now();
    // 可观测日志：只打 token 数/状态，不打 prompt 或输出内容（隐私）。
    LOGI("generate_begin: prompt_tokens=%d max_tokens=%d", static_cast<int>(toks.size()), max_tokens);
    int32_t rc = 0;
    int32_t produced = 0;
    bool stopped = false;

    // ---- 预填充：按 n_batch 分批 ----------------------------------------
    int32_t consumed = 0;
    while (consumed < static_cast<int32_t>(toks.size())) {
        if (e->stop.load(std::memory_order_relaxed)) {
            stopped = true;
            break;
        }
        const int32_t chunk = std::min<int32_t>(e->n_batch,
                                                static_cast<int32_t>(toks.size()) - consumed);
        rc = decode_tokens(e, batch, toks.data() + consumed, chunk, consumed);
        if (rc != 0) {
            // 2 = aborted（abort_callback 返回 true）。这是"用户按了停止"，
            // 不是故障，必须分开，否则界面会把正常停止报成"推理中断"。
            if (rc == 2 || e->stop.load(std::memory_order_relaxed)) {
                stopped = true;
                rc = 0;
                break;
            }
            LOGE("prefill decode failed at %d: rc=%d", consumed, rc);
            break;
        }
        consumed += chunk;
    }

    const auto t_prefill_end = std::chrono::steady_clock::now();
    long long first_token_ms = -1;
    // ---- 逐 token 生成 --------------------------------------------------
    llama_pos pos = static_cast<llama_pos>(toks.size());
    jclass sink_cls = nullptr;
    jmethodID sink_mid = nullptr;
    if (sink != nullptr) {
        sink_cls = env->GetObjectClass(sink);
        // 传字节而不是字符串：字节级 BPE 的单个 token 常常只是半个 UTF-8 字符，
        // NewStringUTF 会把它变成空串/乱码。拼接交给 Kotlin 的 Utf8ChunkDecoder。
        sink_mid = env->GetMethodID(sink_cls, "onToken", "([B)V");
        if (sink_mid == nullptr) {
            // 签名对不上时不能静默：那会表现为"有 token 计数但一个字都没有"，
            // 看起来像模型不输出，实际是桥断了。
            LOGE("TokenSink.onToken([B)V not found; token text will be lost");
            env->ExceptionClear();
            sink = nullptr;
        }
    }

    while (rc == 0 && !stopped && produced < max_tokens) {
        if (e->stop.load(std::memory_order_relaxed)) {
            stopped = true;
            break;
        }

        const llama_token id = llama_sampler_sample(smpl, e->ctx, -1);
        if (id == LLAMA_TOKEN_NULL) {
            rc = GEN_DECODE_FAILED;
            break;
        }
        if (llama_vocab_is_eog(e->vocab, id)) {
            break;
        }

        if (produced == 0) {
            first_token_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                    std::chrono::steady_clock::now() - t_start).count();
        }
        std::string piece;
        if (token_to_text(e->vocab, id, piece) && !piece.empty() && sink != nullptr) {
            jbyteArray bytes = env->NewByteArray(static_cast<jsize>(piece.size()));
            if (bytes != nullptr) {
                env->SetByteArrayRegion(bytes, 0, static_cast<jsize>(piece.size()),
                                        reinterpret_cast<const jbyte *>(piece.data()));
                env->CallVoidMethod(sink, sink_mid, bytes);
                env->DeleteLocalRef(bytes);
                // 回调里如果抛了异常，不往上扔：那会让 JNI 栈处于待处理状态，
                // 后续调用全乱。清掉并当作"没有接收方"。
                if (env->ExceptionCheck()) {
                    env->ExceptionDescribe();
                    env->ExceptionClear();
                    sink = nullptr;
                }
            }
        }
        produced++;

        // 最后一个 token 之后不用再解码：省一次前向，也避免越界。
        if (produced >= max_tokens) {
            break;
        }

        llama_token next = id;
        rc = decode_tokens(e, batch, &next, 1, pos);
        pos += 1;
        if (rc != 0) {
            if (rc == 2 || e->stop.load(std::memory_order_relaxed)) {
                stopped = true;
                rc = 0;
                break;
            }
            LOGE("decode failed after %d tokens: rc=%d", produced, rc);
            break;
        }
    }

    const auto t_end = std::chrono::steady_clock::now();
    const long long gen_ms =
            std::chrono::duration_cast<std::chrono::milliseconds>(t_end - t_start).count();

    llama_batch_ext_free(batch);
    llama_sampler_free(smpl);

    if (stats != nullptr && env->GetArrayLength(stats) >= 3) {
        jint values[3] = {
                static_cast<jint>(toks.size()),
                static_cast<jint>(produced),
                static_cast<jint>(gen_ms),
        };
        env->SetIntArrayRegion(stats, 0, 3, values);
    }
    if (sink_cls != nullptr) {
        env->DeleteLocalRef(sink_cls);
    }

    // nativeGenerate 真正返回的日志：真机验收靠它证明 Dart 超时 stop 后
    // 原生调用确实收尾，而不是永远占着单线程执行器。
    const auto t_return = std::chrono::steady_clock::now();
    const long long return_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
            t_return.time_since_epoch()).count();
    const long long stop_ms = e->stop_ms.load(std::memory_order_relaxed);
    const long long prefill_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
            t_prefill_end - t_start).count();
    const long long cleanup_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
            t_return - t_end).count();
    LOGI("generate_return: status=%d stopped=%d prompt_tokens=%d prefill_tokens=%d "
         "prefill_ms=%lld first_token_ms=%lld produced=%d generation_ms=%lld "
         "cleanup_ms=%lld stop_to_return_ms=%lld ms=%lld",
         rc, stopped ? 1 : 0, static_cast<int>(toks.size()), consumed,
         prefill_ms, first_token_ms, produced,
         first_token_ms < 0 ? -1LL : gen_ms - first_token_ms, cleanup_ms,
         stop_ms == 0 ? -1LL : return_ms - stop_ms, gen_ms);
    if (stopped) {
        return GEN_STOPPED;
    }
    if (rc != 0) {
        return GEN_DECODE_FAILED;
    }
    return GEN_OK;
}

JNIEXPORT void JNICALL
Java_cn_edu_cumt_taskflow_LocalLlmBridge_nativeStop(JNIEnv *, jclass, jlong handle) {
    Engine * e = as_engine(handle);
    if (e != nullptr) {
        // 只置标志，不取锁：调用方可能是正在等生成结束的界面线程。
        const long long now_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                std::chrono::steady_clock::now().time_since_epoch()).count();
        e->stop_ms.store(now_ms, std::memory_order_relaxed);
        e->stop.store(true, std::memory_order_relaxed);
        LOGI("stop_requested: handle=%lld", static_cast<long long>(handle));
    }
}

// 返回 true 表示已释放；false 表示正在生成，拒绝卸载（上层要提示"先停止"）。
JNIEXPORT jboolean JNICALL
Java_cn_edu_cumt_taskflow_LocalLlmBridge_nativeUnload(JNIEnv *, jclass, jlong handle) {
    Engine * e = as_engine(handle);
    if (e == nullptr) {
        return JNI_TRUE;
    }
    std::unique_lock<std::mutex> guard(e->mu, std::try_to_lock);
    if (!guard.owns_lock()) {
        return JNI_FALSE;
    }
    if (e->ctx != nullptr) {
        llama_free(e->ctx);
        e->ctx = nullptr;
    }
    if (e->model != nullptr) {
        llama_model_free(e->model);
        e->model = nullptr;
    }
    e->vocab = nullptr;
    delete e;
    return JNI_TRUE;
}

} // extern "C"
