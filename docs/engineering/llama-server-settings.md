# llama.cpp server launch settings

`ServerLaunchSettings` is the existing immutable launch snapshot.
`ServerLaunchSettingsLoader` reads/writes it through `KvStorage`, and
`ServerLaunchArgsBuilder` converts it to llama-server arguments. Settings are
saved immediately and apply on the next server start; editing them does not
restart a running server.

## Embeddings

- Embedding controls follow mmap at the end of the Advanced section.
- **Enable embeddings** defaults to off. Enabling it adds `--embeddings` to
  support embedding requests, including `/v1/embeddings`. Dedicated GGUF
  embedding models are recommended for semantic retrieval.
- Pooling defaults to **model default**: omit `--pooling` so llama.cpp uses model
  metadata. The explicit choices are `last`, `mean` and `cls`. Pooling is only
  shown/applied when embeddings are enabled; disabling the toggle preserves the
  selection.
- `none` is not compatible with `/v1/embeddings`, and `rank` is for reranking, so
  neither is offered. If model metadata does not define compatible pooling,
  select the pooling required by that model.
- The toggle controls embedding service support. Actual chat and embedding
  capabilities depend on the model and pooling configuration, so the page does
  not claim that enabling it prevents chat. Model selection/loading, chat
  readiness and runtime lifecycle retain their existing behavior.

## KV cache

K and V have independent selectors, both defaulting to `f16`, mapped to
`--cache-type-k` and `--cache-type-v`. The offered types are `f32`, `f16`, `bf16`,
`q8_0`, `q4_0`, `q4_1`, `iq4_nl`, `q5_0` and `q5_1`, as documented in the bundled
[server reference](../../llama-server-README.md). Backend/model support still
determines whether a particular type can run.

Quantized V requires Flash Attention. The config page explains that users must
select Auto or Enable; it does not silently change the existing Flash Attention
setting. With the bundled v1.0.0, Auto enables Flash Attention for quantized V,
while Off rejects it. Native model/backend checks remain llama.cpp's responsibility.

All new controls are llama.cpp-only. Existing installations use the defaults
when preferences are absent or contain unknown enum values. Reset restores
embeddings off, model-default pooling and `f16` for both caches.

## Custom startup arguments

The llama.cpp-only Startup arguments section follows Logs and has one optional
multiline field, `customArgs`, defaulting to empty. Preferences preserve the exact
input, including whitespace and unfinished edits. Clearing the field or resetting
settings removes the extra arguments. Changes apply on the next server start.
The field description explains overriding, model/network restrictions and input
syntax, warns about invalid arguments, and links to the upstream
[server parameter documentation](https://github.com/ggml-org/llama.cpp/tree/master/tools/server).

Below the field, **View startup command** opens a scrollable dialog with the
current configuration and selected model's next-start command, plus a copy
button. The provider reuses `ServerLaunchArgsBuilder`, the GGUF repository and
the current backend probe result; previewing does not launch/probe a process,
change model selection or restart serving. The executable path, model, active
mmproj, page options and appended custom arguments retain their order. Values
are quoted for copying, and the dialog uses the complete values without log
redaction or truncation. With no selected model, model path/name placeholders
are shown; a missing selected model or malformed custom input reports an error.
Actual startup still refreshes device availability before resolving offload.

`ServerCustomArgsParser` splits spaces/newlines, single/double quotes, escaped
characters and backslash-newline continuations into argv. Single quotes keep
backslashes literal; double quotes preserve ordinary backslashes. No shell is
used, and variables, command substitution and shell operators are not expanded.
Use llama.cpp's `--option value` syntax. Unknown options and their value/range
checks remain native responsibilities.

The builder appends custom argv after every generated option, including device
offload. Later scalar options (context, threads, KV types, etc.) override earlier
page settings; repeatable options and boolean combinations retain llama.cpp's
own behavior. The app does not rewrite the page controls from custom input.

Connection/primary-model ownership stays with the app: host, port, API keys and
key files, TLS settings, model paths/download sources, model aliases, mmproj
selection and router model directories/presets cannot be supplied here. The
small protected list includes the bundled v1.0.0 short aliases and catches
underscore/equals spellings. Other inference/backend options remain available.

Malformed quotes, trailing escapes, null characters and protected options show
localized inline errors. The shared builder repeats these checks for every
launch, including starts from chat/model selection; invalid input produces a
typed runtime error before the model process starts. Model switching and MNN
serving keep their existing lifecycle and configuration behavior.

Startup diagnostics record argument counts and a `Command:` info log before
starting the process. The command joins the executable path and all final
arguments with spaces, preserving their order, including custom arguments.
It uses the ordinary `AppLogger` path with credential redaction and the
8192-character message limit in the log page, persisted logs and restored
history. This display does not change argv or invoke a shell.

Process-launch failures record exception type/OS error metadata. A per-process
log redactor masks supplied credentials, file paths and inline template/grammar
values if native output echoes them, while retaining ordinary native errors.
Stdout/stderr use line buffering so values split across output chunks are still
masked. Existing `AppLogger` retention and credential redaction remain in use.

## Verification

Focused coverage lives in `server_launch_args_builder_test`,
`server_launch_settings_loader_test`, `server_config_provider_test` and
`server_config_page_test`. It checks argument mapping, pooling omission,
persistence/reset and llama.cpp-only UI interactions. Device verification should
start a dedicated embedding model, call `/v1/embeddings` and exercise the selected
KV types on supported chat models/backends.

Custom-argument coverage adds parser/quoting/ownership checks, raw preference
round trips, inline errors and reset, append order, model-switch propagation,
invalid-launch rejection and per-process log masking. Device verification should
also start with extra inference options and confirm the effective settings and
native errors for unsupported options.
