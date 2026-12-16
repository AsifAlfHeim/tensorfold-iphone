// Private Simulator-only contract for the no-engine stubs. This is not the hardware engine's ABI.
// Hardware builds continue to import the pinned engine's vendor/ios/tfqwen4.h.
#pragma once
#include <TargetConditionals.h>
#if !TARGET_OS_SIMULATOR
#error This header must only be used for Simulator builds.
#endif
#include <stddef.h>
#include <stdint.h>

typedef struct TFQwen4Session TFQwen4Session;
typedef int (*TFQwen4Piece)(void *user, const uint8_t *bytes, size_t length);
typedef struct {
    double load_seconds;
    double prefill_seconds;
    double decode_seconds;
    double prefill_tokens_per_second;
    double decode_tokens_per_second;
    uint32_t prompt_tokens;
    uint32_t generated;
    uint32_t context_tokens;
    int error_code;
    char error_name[256];
} TFQwen4Stats;

int tf_qwen4_greedy(const char *, const uint32_t *, size_t, uint32_t *, size_t, size_t, TFQwen4Stats *);
TFQwen4Session *tf_qwen4_open(const char *, size_t, TFQwen4Stats *);
int tf_qwen4_chat(TFQwen4Session *, const char *, size_t, size_t, float, TFQwen4Piece, void *, TFQwen4Stats *);
int tf_qwen4_prime(TFQwen4Session *, TFQwen4Stats *);
int tf_qwen4_reset(TFQwen4Session *);
void tf_qwen4_close(TFQwen4Session *);
