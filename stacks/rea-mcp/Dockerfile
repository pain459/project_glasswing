# REA MCP server over streamable HTTP.
#
# REA (Reverse Engineer Anything) is distributed as an npm package with
# pre-compiled dist/ included. supergateway bridges the stdio server
# to the streamable HTTP transport that OpenCode's remote MCP client speaks.
#
# Includes JDK 25 + Ghidra 12.2 for native binary disassembly (6502, etc.)

# Stage 1: Download JDK and Ghidra
FROM alpine:3.20 AS downloader

RUN apk add --no-cache curl unzip

# Download JDK 25
RUN curl -fsSL "https://github.com/adoptium/temurin25-binaries/releases/download/jdk-25.0.1%2B8/OpenJDK25U-jdk_x64_linux_hotspot_25.0.1_8.tar.gz" -o /jdk.tar.gz

# Download Ghidra 12.2
RUN curl -fsSL "https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_12.2_build/ghidra_12.2_PUBLIC_20261016.zip" -o /ghidra.zip

# Stage 2: Final image
FROM node:22-slim

RUN npm install --global --no-fund --no-audit "rea-agents@7.0.0" \
    "supergateway@4.4.0" \
 && apt-get update && apt-get install -y --no-install-recommends procps unzip \
 && rm -rf /var/lib/apt/lists/*

# Copy JDK from downloader stage
COPY --from=downloader /jdk.tar.gz /tmp/jdk.tar.gz
RUN mkdir -p /opt/java \
 && tar -xzf /tmp/jdk.tar.gz -C /opt/java --strip-components=1 \
 && rm /tmp/jdk.tar.gz

# Copy Ghidra from downloader stage
COPY --from=downloader /ghidra.zip /tmp/ghidra.zip
RUN unzip -q /tmp/ghidra.zip -d /opt/ \
 && mv /opt/ghidra_12.2_PUBLIC /opt/ghidra \
 && rm /tmp/ghidra.zip \
 && chmod +x /opt/ghidra/support/analyzeHeadless

ENV JAVA_HOME=/opt/java
ENV GHIDRA_INSTALL_DIR=/opt/ghidra
ENV NODE_ENV=production

EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:8000/healthz').then(r => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"

# supergateway bridges REA's stdio MCP to streamable HTTP.
# --stateful keeps one MCP session per client. REA uses session state for
# open binary targets, retained Evidence, and analysis settings across turns.
CMD ["sh", "-c", "exec supergateway \
  --stdio 'rea mcp' \
  --outputTransport streamableHttp \
  --port 8000 \
  --streamableHttpPath /mcp \
  --stateful \
  --healthEndpoint /healthz \
  --logLevel info"]