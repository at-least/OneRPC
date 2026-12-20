# What the whole gate runs in on Linux: Debian 13 with Swift, and what OneGate and the steps start.
FROM swift:6.4.3-trixie
RUN apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -qy --no-install-recommends \
    ca-certificates curl openjdk-21-jdk-headless xz-utils \
    && rm -rf /var/lib/apt/lists/*
# not Debian's, which takes no type out of TypeScript
RUN set -eu; \
    curl -fsSL https://nodejs.org/dist/v26.13.0/node-v26.13.0-linux-x64.tar.xz -o /tmp/node; \
    echo "d28a96af6c38596f6d9d97c0ee531c13d238d757742387d1928de822d959e997  /tmp/node" | sha256sum --check --quiet; \
    tar -xJf /tmp/node -C /usr/local --strip-components 1 --exclude='*/*.md' --exclude='*/LICENSE'; \
    rm /tmp/node
