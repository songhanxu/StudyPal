FROM node:22-bookworm-slim
WORKDIR /srv/studypal
ENV NODE_ENV=production HOST=0.0.0.0 PORT=8788
COPY package.json ./
COPY server ./server
USER node
CMD ["node", "--experimental-sqlite", "--no-warnings", "server/index.mjs"]
