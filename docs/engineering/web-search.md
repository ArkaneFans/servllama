# Web search

## Flow

The chat input search button opens a sheet with the assistant's search switch,
provider selection and a settings shortcut. Enabling search shows the provider
list; disabling it hides the list and preserves selection. Choosing a provider
selects it globally, enables search and closes the sheet. The input button shows
the provider logo when search is enabled with a selected provider, and a neutral
search icon otherwise.

Conversations using the same assistant share the switch. Users can enable search
before selecting a model. Settings → Search services manages provider
configurations, ordering, deletion and the result limit (default 5, range 1–10).
Editors can test their draft configuration independently of chat.

## Providers

| Provider | Configuration and requests |
|---|---|
| Bing | Public HTML search; no API key. |
| DuckDuckGo | Public HTML search; optional region, default `us-en`, sent as `kl`. |
| Tavily | JSON API with a configurable endpoint, API key and search depth. |
| SearXNG | Instance URL, optional comma-separated engines and language; username and password enable HTTP Basic Auth when both are filled in. Passwords are preserved verbatim. |
| DeepSeek | API key; calls `/v1/tools/search` with the query, count and `need_content: false`. Queries allow up to 128 Unicode characters. Results prefer `summary`, falling back to `snippet`. |

## Storage and execution

| Data | Storage |
|---|---|
| Assistant search switch | `Assistant.searchEnabled` in SQLite `assistants.config`. |
| Provider names, order, configuration and credentials | SQLite `search_services`. |
| Global selected provider ID and result limit | SharedPreferences through `KvStorage`. |

`ChatRunner` captures the provider configuration and limit in execution memory
when sending. `AgentToolService` supplies `web_search` according to the assistant
switch to models with tool-calling support; the model decides when to search.
Configuration edits affect the next Run. Disabling search cancels the Run;
deleting a provider blocks further calls and clears selection if it was selected.

Tool parts retain queries, source URLs, titles, excerpts, retrieval time and
execution state. History remains readable after provider deletion. Configuration
and credentials stay out of Run snapshots and receipts. Requests share chat
cancellation and response/result limits; diagnostics record lifecycle metadata.

Initialization seeds Bing/DuckDuckGo and converts legacy assistant search grants
once. Its SQLite marker prevents deleted configurations from being recreated.
