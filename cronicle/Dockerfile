FROM tezos/tezos:octez-v25.3 AS octez

FROM soulteary/cronicle:0.9.80

# Uncomment if you have a patched comm.js for custom master/slave communication
# COPY comm.js /opt/cronicle/lib/comm.js

# Install common utilities needed by plugins
RUN apk add --no-cache \
    restic \
    openssh-client \
    smartmontools \
    sysstat \
    procps \
    util-linux \
    coreutils \
    bash \
    sqlite \
    postgresql16-client \
    gmp libev hidapi libffi

# octez-client for the tezos-payout plugin (pickle). Keep the tag in step with
# the node in ~/tezos-node/docker-compose.yml on pickle.
COPY --from=octez /usr/local/bin/octez-client /usr/local/bin/octez-client
RUN octez-client --version
