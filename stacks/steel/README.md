# Steel Browser

Self-hosted Steel browser API for Glasswing. Published on the LAN at
`${GLASSWING_HOST_IP}:${STEEL_PORT}`; the MCP stack reaches it internally at
`http://steel:3000` on the shared `glasswing` network.

The image is built from a pinned `ghcr.io/steel-dev/steel-browser` digest by
`Dockerfile`. Upstream forwards the MCP client's `Host` header to Chromium's
DevTools endpoint; Chromium answers any non-IP/non-localhost `Host` with HTTP
500, which breaks every CDP WebSocket (`Unexpected server response: 500`).
The build sets `changeOrigin: true` on the proxy so the `Host` is rewritten to
the CDP target. See https://github.com/steel-dev/steel-browser/pull/297.

Replace or bump the digest in `Dockerfile` deliberately. To verify the fix end
to end:

```bash
make rebuild STACK=steel
make rebuild STACK=steel-mcp
python3 scripts/mcp-preflight.py --name steel http://127.0.0.1:8002/mcp
```

Then create a session through the MCP and navigate/snapshot a page; these must
succeed without a CDP 500.
