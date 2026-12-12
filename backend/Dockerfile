FROM node:20-alpine

ENV NODE_ENV=production \
    PORT=8787 \
    HOST=0.0.0.0

WORKDIR /app
COPY --chown=node:node package.json server.js ./
COPY --chown=node:node src ./src
COPY --chown=node:node tools ./tools

# Where FF_DATA_FILE can live: a volume mounted here starts out owned by "node".
RUN mkdir -p /data && chown node:node /data

# The official image ships an unprivileged "node" user.
USER node

EXPOSE 8787

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s \
  CMD wget -q -O /dev/null "http://127.0.0.1:${PORT}/healthz" || exit 1

# Run node directly (not npm) so SIGTERM reaches the server.
CMD ["node", "server.js"]
