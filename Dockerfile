FROM node:20-bookworm AS deps

WORKDIR /server
RUN corepack enable

COPY package.json yarn.lock .yarnrc.yml turbo.json ./
COPY apps/backend/package.json apps/backend/package.json
RUN yarn install

FROM deps AS build

COPY apps/backend apps/backend
RUN yarn workspace @dtc/backend build

FROM node:20-bookworm AS runner

WORKDIR /server
ENV NODE_ENV=production
RUN corepack enable

COPY --from=build /server /server

WORKDIR /server/apps/backend/.medusa/server
EXPOSE 9000

CMD ["node", "/server/node_modules/@medusajs/cli/cli.js", "start"]
