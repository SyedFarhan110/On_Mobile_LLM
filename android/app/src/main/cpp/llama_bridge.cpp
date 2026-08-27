// llama_bridge.cpp
//
// Implementation notes:
//   This mirrors the structure of llama.cpp's own
//   `examples/simple-chat/simple-chat.cpp`. If this fails to compile against
//   the commit you pinned in fetch_llama_cpp.sh, open that file in your
//   checked-out llama.cpp and diff function names -- the public API
//   occasionally gets renamed (e.g. llama_new_context_with_model ->
//   llama_init_from_model). The *shape* of the pipeline (load model -> make
//   context -> tokenize -> decode loop -> sample) has been stable for a long
//   time; only exact symbol names drift.

#include "llama_bridge.h"
#include "llama.h"

#include <cstring>
#include <cstdio>
#include <string>
#include <vector>
#include <mutex>

namespace {

struct Session {
    llama_model*   model   = nullptr;
    llama_context* ctx     = nullptr;
    llama_sampler* sampler = nullptr;
    const llama_vocab* vocab = nullptr;

    std::vector<llama_token> tokens;   // full token history for this turn
    int n_past = 0;                    // tokens already decoded into the KV cache
    int n_ctx  = 2048;
    bool finished = true;
};

std::once_flag g_backend_init_flag;

void ensure_backend_init() {
    std::call_once(g_backend_init_flag, []() {
        llama_backend_init();
    });
}

// Builds the Qwen ChatML-style prompt. Qwen2.5-Instruct was trained with:
//   <|im_start|>system\n{system}<|im_end|>\n
//   <|im_start|>user\n{user}<|im_end|>\n
//   <|im_start|>assistant\n
std::string build_prompt(const char* system_prompt, const char* user_prompt) {
    std::string sys = (system_prompt && system_prompt[0])
        ? system_prompt
        : "You are a helpful assistant.";
    std::string out;
    out += "<|im_start|>system\n";
    out += sys;
    out += "<|im_end|>\n<|im_start|>user\n";
    out += user_prompt;
    out += "<|im_end|>\n<|im_start|>assistant\n";
    return out;
}

} // namespace

extern "C" {

LLAMA_BRIDGE_EXPORT LlamaSession llama_bridge_init(const char* model_path,
                                int n_ctx,
                                int n_threads,
                                int n_gpu_layers) {
    ensure_backend_init();

    llama_model_params mparams = llama_model_default_params();
    mparams.n_gpu_layers = n_gpu_layers; // 0 on most Android phones (CPU only)

    llama_model* model = llama_model_load_from_file(model_path, mparams);
    if (!model) {
        return nullptr;
    }

    llama_context_params cparams = llama_context_default_params();
    cparams.n_ctx         = n_ctx;
    cparams.n_batch       = 512;
    cparams.n_threads     = n_threads;
    cparams.n_threads_batch = n_threads;

    llama_context* ctx = llama_init_from_model(model, cparams);
    if (!ctx) {
        llama_model_free(model);
        return nullptr;
    }

    // Simple greedy-ish sampler chain: top-k -> top-p -> temperature -> dist.
    // Tuned defaults get overridden per-call in start_generation().
    llama_sampler_chain_params sparams = llama_sampler_chain_default_params();
    llama_sampler* sampler = llama_sampler_chain_init(sparams);
    llama_sampler_chain_add(sampler, llama_sampler_init_top_k(40));
    llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.9f, 1));
    llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.7f));
    llama_sampler_chain_add(sampler, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));

    Session* session = new Session();
    session->model   = model;
    session->ctx     = ctx;
    session->sampler = sampler;
    session->vocab   = llama_model_get_vocab(model);
    session->n_ctx   = n_ctx;

    return static_cast<LlamaSession>(session);
}

LLAMA_BRIDGE_EXPORT int llama_bridge_start_generation(LlamaSession handle,
                                   const char* system_prompt,
                                   const char* user_prompt,
                                   float temperature,
                                   float top_p,
                                   int top_k) {
    Session* s = static_cast<Session*>(handle);
    if (!s) return -1;

    // Rebuild the sampler chain with the caller's sampling params.
    llama_sampler_free(s->sampler);
    llama_sampler_chain_params sparams = llama_sampler_chain_default_params();
    s->sampler = llama_sampler_chain_init(sparams);
    llama_sampler_chain_add(s->sampler, llama_sampler_init_top_k(top_k > 0 ? top_k : 40));
    llama_sampler_chain_add(s->sampler, llama_sampler_init_top_p(top_p > 0 ? top_p : 0.9f, 1));
    llama_sampler_chain_add(s->sampler, llama_sampler_init_temp(temperature > 0 ? temperature : 0.7f));
    llama_sampler_chain_add(s->sampler, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));

    std::string prompt = build_prompt(system_prompt, user_prompt);

    // Tokenize.
    int n_tokens_max = (int)prompt.size() + 32;
    std::vector<llama_token> tokens(n_tokens_max);
    int n_tokens = llama_tokenize(s->vocab, prompt.c_str(), (int32_t)prompt.size(),
                                   tokens.data(), n_tokens_max,
                                   /*add_special=*/true, /*parse_special=*/true);
    if (n_tokens < 0) {
        tokens.resize(-n_tokens);
        n_tokens = llama_tokenize(s->vocab, prompt.c_str(), (int32_t)prompt.size(),
                                   tokens.data(), (int32_t)tokens.size(),
                                   true, true);
    }
    tokens.resize(n_tokens);

    if (n_tokens >= s->n_ctx) {
        return -2; // prompt too long for the context window
    }

    // Prefill: decode the whole prompt in one batch.
    llama_batch batch = llama_batch_get_one(tokens.data(), (int32_t)tokens.size());
    if (llama_decode(s->ctx, batch) != 0) {
        return -3;
    }

    s->tokens = std::move(tokens);
    s->n_past = (int)s->tokens.size();
    s->finished = false;
    return 0;
}

LLAMA_BRIDGE_EXPORT char* llama_bridge_next_token(LlamaSession handle) {
    Session* s = static_cast<Session*>(handle);
    if (!s || s->finished) return nullptr;

    if (s->n_past >= s->n_ctx) {
        s->finished = true;
        return nullptr;
    }

    // Sample the next token from the logits of the last decode() call.
    llama_token new_token = llama_sampler_sample(s->sampler, s->ctx, -1);
    llama_sampler_accept(s->sampler, new_token);

    if (llama_vocab_is_eog(s->vocab, new_token)) {
        s->finished = true;
        return nullptr;
    }

    // Detokenize this single token into UTF-8 text.
    char piece_buf[256];
    int n = llama_token_to_piece(s->vocab, new_token, piece_buf, sizeof(piece_buf),
                                  /*lstrip=*/0, /*special=*/false);
    if (n < 0) {
        s->finished = true;
        return nullptr;
    }

    // Feed this token back in so the next call can sample token N+1.
    llama_batch batch = llama_batch_get_one(&new_token, 1);
    if (llama_decode(s->ctx, batch) != 0) {
        s->finished = true;
        return nullptr;
    }
    s->n_past += 1;

    char* out = static_cast<char*>(malloc(n + 1));
    memcpy(out, piece_buf, n);
    out[n] = '\0';
    return out;
}

LLAMA_BRIDGE_EXPORT void llama_bridge_free_string(char* str) {
    if (str) free(str);
}

LLAMA_BRIDGE_EXPORT void llama_bridge_reset(LlamaSession handle) {
    Session* s = static_cast<Session*>(handle);
    if (!s) return;
    llama_memory_clear(llama_get_memory(s->ctx), /*data=*/true);
    s->tokens.clear();
    s->n_past = 0;
    s->finished = true;
}

LLAMA_BRIDGE_EXPORT void llama_bridge_free(LlamaSession handle) {
    Session* s = static_cast<Session*>(handle);
    if (!s) return;
    if (s->sampler) llama_sampler_free(s->sampler);
    if (s->ctx)     llama_free(s->ctx);
    if (s->model)   llama_model_free(s->model);
    delete s;
}

} // extern "C"
