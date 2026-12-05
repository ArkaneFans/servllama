# llama.cpp server launch settings

`ServerLaunchSettings` is the immutable launch snapshot. `ServerLaunchSettingsLoader`
persists preferences through `KvStorage`, and `ServerLaunchArgsBuilder` produces argv.
Settings apply on the next start without restarting a running server. The
controls below belong to llama.cpp; MNN uses its own configuration.

## Embeddings

The Advanced section ends with **Enable embeddings**, off by default. It adds
`--embeddings` to support requests such as `/v1/embeddings`. Chat and embedding
capabilities depend on the model and pooling configuration; model switching
and chat use the existing runtime flow.

Pooling defaults to model metadata by omitting `--pooling`. Explicit choices
are `last`, `mean` and `cls`, shown and applied only while embeddings are enabled.
Disabling the toggle preserves the selection. `none` is incompatible with
`/v1/embeddings`, and `rank` is for reranking, so neither is offered.

## KV cache

K and V have independent selectors mapped to `--cache-type-k` and
`--cache-type-v`, both defaulting to `f16`. Choices are `f32`, `f16`, `bf16`,
`q8_0`, `q4_0`, `q4_1`, `iq4_nl`, `q5_0` and `q5_1`; support depends on the
model/backend. Quantized V requires Flash Attention: the page explains using
Auto or Enable and leaves the selection to the user. llama.cpp validates native
compatibility.

Missing or unknown preference values use defaults. Reset restores embeddings
off, model-default pooling and `f16` for both caches.

## Custom startup arguments

Startup arguments follows Logs and contains the optional multiline `customArgs`
field. Preferences retain the exact input, including unfinished edits; clearing
or resetting removes it. The description explains input syntax, overrides and
model/network restrictions, with a link to the upstream
[server parameter reference](https://github.com/ggml-org/llama.cpp/tree/master/tools/server).

`ServerCustomArgsParser` handles spaces/newlines, quotes, escaped characters
and backslash-newline continuations. Single quotes preserve backslashes;
double quotes preserve ordinary backslashes. Input becomes argv directly,
without shell expansion. Use llama.cpp's `--option value` syntax.

Custom arguments follow all generated options, including backend offload.
Later scalar options override page values; repeatable options and boolean
combinations follow llama.cpp semantics. Effective overrides do not rewrite
page controls. Unknown options and value/range errors are handled by upstream.

The app owns host, port, API keys, TLS, model paths/download sources, aliases,
mmproj and router model directories/presets. Protected options include their
short aliases and underscore/equals spellings. Malformed quotes, trailing
escapes, NUL and protected options show inline errors. The shared builder
validates every launch, including starts from chat and model selection.

## Command preview and logs

**View startup command** opens a scrollable, copyable dialog using the current
configuration, selected GGUF and cached backend probe result. Preview reuses the
launch builder and does not start or probe the engine. Values are quoted and
shown in full. No selected model produces placeholders; a missing model record or
malformed custom input report errors. Actual startup refreshes backend availability.

CPU and JNI share the builder and emit a `Command:` info log containing the
executable and final arguments. `AppLogger` applies shared credential redaction
and its message limit. CPU stdout/stderr also pass through a per-process redactor
for echoed credentials, paths and inline template/grammar values.

JNI uses the upstream parser without an additional native whitelist or logging
parameter scan. Debug passes verbosity 5 directly; native log delivery and
cleanup are described in [the JNI design](llama-jni-backends.md).

## Verification

Focused tests cover argument mapping, preference/reset behavior, quoting,
protected options, overrides, preview/copy and shared model-switch launches.
Device checks should exercise `/v1/embeddings`, supported KV types and custom
arguments, including native errors for unsupported combinations.
