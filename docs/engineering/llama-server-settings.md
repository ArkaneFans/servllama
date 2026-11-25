# llama.cpp server launch settings

`ServerLaunchSettings` is the existing immutable launch snapshot.
`ServerLaunchSettingsLoader` reads/writes it through `KvStorage`, and
`ServerLaunchArgsBuilder` converts it to llama-server arguments. Settings are
saved immediately and apply on the next server start; editing them does not
restart a running server.

## Embeddings

- Embedding mode defaults to off. Enabling it adds `--embeddings`, for dedicated
  GGUF embedding models and the `/v1/embeddings` endpoint.
- Pooling defaults to **model default**: omit `--pooling` so llama.cpp uses model
  metadata. The explicit choices are `last`, `mean` and `cls`. Pooling is only
  shown/applied in embedding mode; disabling the mode preserves the selection.
- `none` is not compatible with `/v1/embeddings`, and `rank` is for reranking, so
  neither is offered. If model metadata does not define compatible pooling,
  select the pooling required by that model.
- The config page explains that embedding mode cannot serve chat. Model
  selection/loading, chat readiness and runtime lifecycle retain their existing
  behavior; there is no additional purpose state or chat gate.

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
embedding mode off, model-default pooling and `f16` for both caches.

## Verification

Focused coverage lives in `server_launch_args_builder_test`,
`server_launch_settings_loader_test`, `server_config_provider_test` and
`server_config_page_test`. It checks argument mapping, pooling omission,
persistence/reset and llama.cpp-only UI interactions. Device verification should
start a dedicated embedding model, call `/v1/embeddings` and exercise the selected
KV types on supported chat models/backends.
