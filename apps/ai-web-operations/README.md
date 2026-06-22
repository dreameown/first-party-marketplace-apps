# AI Web Operations

`ai.web-operations` publishes NexusGen built-in web tools through the app marketplace.

This app has no Docker runtime, installer scripts, browser daemon, or hidden public search endpoint. It enables governance metadata for in-process tools that use the current NexusGen caller and require `network_request`.

Supported operations:

- `webSearch`: searches through the configured system search provider.
- `webReadPage`: reads a public HTTP/HTTPS page and extracts title and text.
- `webExtractLinks`: reads a public HTTP/HTTPS page and extracts links.

Search provider configuration:

- `NAS_WEB_SEARCH_PROVIDER=1` enables SearXNG.
- `NAS_WEB_SEARCH_SEARXNG_BASE_URL` points to the trusted SearXNG base URL.

User-provided page URLs are restricted to public HTTP/HTTPS addresses. Localhost, private networks, multicast, link-local, and non-HTTP protocols are blocked. Browser automation such as login, click, script execution, and form submission belongs in a separate browser runtime app, not this builtin capability declaration.
