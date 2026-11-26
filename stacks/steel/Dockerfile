# Steel Browser with a local fix for self-hosted CDP proxying.
#
# Upstream forwards the client's Host header (steel:3000) to Chromium's
# DevTools endpoint. Chrome rejects a non-IP/non-localhost Host header on the
# /devtools/* and /json/* endpoints with HTTP 500, so every CDP WebSocket that
# steel-mcp opens fails with:
#
#   Could not open a browser connection: Unexpected server response: 500
#
# Setting changeOrigin on the proxy rewrites Host to the CDP target
# (127.0.0.1:9222), which Chrome accepts.
#
# Upstream fix (open PR at the time of writing):
#   https://github.com/steel-dev/steel-browser/pull/297
#
# The image only publishes :latest, so pin the digest to keep this patch
# applicable to a known build. Bump the digest deliberately and re-verify the
# flow described above when updating.

FROM ghcr.io/steel-dev/steel-browser@sha256:c17c1db0b4c16663f6650c7c9b3346ce138863d16afe6c8cb0a62ed0dd0fcd12

RUN set -eu; \
    file=/app/api/build/services/cdp/cdp.service.js; \
    grep -q 'target: this.wsEndpoint,' "$file"; \
    sed -i 's/target: this.wsEndpoint,/target: this.wsEndpoint, changeOrigin: true,/' "$file"; \
    grep -q 'changeOrigin: true' "$file"
