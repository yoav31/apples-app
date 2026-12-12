FROM node:22-alpine

WORKDIR /app

# Copy only the dependency files first, so Docker can cache this layer
# and skip "npm ci" when only the code changes
COPY package*.json ./
RUN npm ci --omit=dev

COPY server.js ./

# Do not run as root inside the container
USER node

EXPOSE 3000

# Docker marks the container "healthy" only when /health answers
HEALTHCHECK --interval=10s --timeout=3s --retries=3 \
  CMD wget -qO- http://localhost:3000/health || exit 1

CMD ["node", "server.js"]
