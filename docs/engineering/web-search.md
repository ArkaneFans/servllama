# Web search

## Product flow

The chat input search button opens a picker with Off, configured services and a
management link. Choosing a service selects it globally and enables search for
the current assistant. Off changes only the assistant switch. Conversations
using the same assistant share that switch. Users can enable search and choose a
service before selecting a model, including when the current model does not
support tools. Search tools are sent only to models with tool-calling support;
the model decides when to search.

Settings → Search services manages named configurations, ordering, deletion and
the common result limit (default 5, range 1–10). Each editor includes a search
test using its draft configuration, independent of chat and model inference.
Bing and DuckDuckGo use public HTML pages. Tavily uses its search API; SearXNG
uses the configured instance's JSON search endpoint.

## Data and execution

`Assistant.searchEnabled` is stored in the existing assistant JSON. The
`search_services` SQLite table owns service IDs, names, order and configuration,
including credentials. SharedPreferences, accessed through `KvStorage`, stores
the global selected service ID and common limit. Selection uses an ID so
reordering does not change it. Deleting the
selected service clears selection; an empty catalog stays empty.

ChatRunner keeps the existing AgentToolService lifecycle. It supplies
`web_search` according to the assistant switch instead of an ordinary tool grant.
The selected service and limit are copied into execution memory at send time.
Ordinary configuration changes affect the next Run. Revoking the assistant's
switch cancels the Run; a deleted service cannot start another search call.

Tool parts retain the query, source URLs, titles, excerpts, retrieval time and
execution state. No service configuration or credentials are added to Run
snapshots or receipts. Historical results remain readable after service deletion.
Requests share chat cancellation and bounded response/result sizes; diagnostic
logs retain lifecycle metadata without query text, results or credentials.

## Upgrade

Schema 4 adds the search service table without changing conversation/message
ownership. After legacy import and before assistant restoration, one SQLite
transaction initializes Bing/DuckDuckGo, converts each old `web_search` grant to
`searchEnabled`, and removes the retired assistant `webSearch` field. Initialization
writes the restored current assistant's old provider/limit to SharedPreferences
as global defaults. The SQLite marker commits with the converted records so later
launches do not recreate deleted services.
Historical Run JSON and tool parts are not rewritten.
