# Factory dashboard image (D §2.4): one container, no volume. Build from the factory repo root:
#   docker build -f dashboard/Dockerfile -t factory-dashboard .
# At start it needs the product workspaces (bootstrap.sh into /factory/products) and read-only
# tracker tokens; report tokens come from FACTORY_DASHBOARD_TOKENS.
FROM python:3.12-slim
ARG YQ_VERSION=v4.44.3
RUN apt-get update && apt-get install -y --no-install-recommends git jq curl ca-certificates gh \
 && curl -fsSL -o /usr/local/bin/yq https://github.com/mikefarah/yq/releases/download/${YQ_VERSION}/yq_linux_amd64 \
 && chmod +x /usr/local/bin/yq && rm -rf /var/lib/apt/lists/*
WORKDIR /factory
COPY . /factory
ENV PORT=8787
EXPOSE 8787
CMD ["sh", "-c", "for u in $FACTORY_WORKSPACES; do bin/bootstrap.sh \"$u\" || true; done; exec bin/factory-dashboard --host 0.0.0.0 --port $PORT"]
