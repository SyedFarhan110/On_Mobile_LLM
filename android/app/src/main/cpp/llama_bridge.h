// llama_bridge.h
//
// A deliberately tiny, FFI-friendly C API wrapping llama.cpp.
// Dart calls these functions directly via dart:ffi -- no JNI involved.
//
// Design: one blocking call per generated token. A background Dart Isolate
// loops calling llama_next_token() and streams pieces back to the UI
// isolate over a SendPort. This avoids needing native->Dart callbacks.

#ifndef LLAMA_BRIDGE_H
#define LLAMA_BRIDGE_H

#if defined(_MSC_VER)
#define LLAMA_BRIDGE_EXPORT __declspec(dllexport)
#else
#define LLAMA_BRIDGE_EXPORT __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

// Opaque handle to a loaded model + context + sampler + kv-cache state.
typedef void* LlamaSession;

// Loads the model from disk and creates a context. Returns NULL on failure.
// model_path   : absolute path to the .gguf file on the phone's storage
// n_ctx        : context window size (e.g. 2048)
// n_threads    : CPU threads to use for inference (e.g. 4)
// n_gpu_layers : layers to offload (0 = CPU only, safest default on Android)
LLAMA_BRIDGE_EXPORT LlamaSession llama_bridge_init(const char* model_path,
                                int n_ctx,
                                int n_threads,
                                int n_gpu_layers);

// Applies the Qwen chat template to (system_prompt, user_prompt), tokenizes,
// and runs the prefill (prompt) forward pass. Call this once per turn,
// then repeatedly call llama_bridge_next_token() until it returns NULL.
// Returns 0 on success, non-zero on error.
LLAMA_BRIDGE_EXPORT int llama_bridge_start_generation(LlamaSession session,
                                   const char* system_prompt,
                                   const char* user_prompt,
                                   float temperature,
                                   float top_p,
                                   int top_k);

// Decodes exactly one more token and returns its text piece as a newly
// allocated, null-terminated UTF-8 string. Caller MUST free it with
// llama_bridge_free_string(). Returns NULL when generation is finished
// (end-of-generation token hit or n_ctx exhausted).
LLAMA_BRIDGE_EXPORT char* llama_bridge_next_token(LlamaSession session);

// Frees a string returned by llama_bridge_next_token().
LLAMA_BRIDGE_EXPORT void llama_bridge_free_string(char* str);

// Clears the KV cache so the next start_generation() begins a fresh turn.
// Call this between independent conversation turns if you don't want the
// model to see prior turns, or skip it to keep multi-turn context.
LLAMA_BRIDGE_EXPORT void llama_bridge_reset(LlamaSession session);

// Frees the model, context and sampler. Call when done with the session.
LLAMA_BRIDGE_EXPORT void llama_bridge_free(LlamaSession session);

#ifdef __cplusplus
}
#endif

#endif // LLAMA_BRIDGE_H
