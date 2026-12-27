FROM hexpm/elixir:1.20.5-erlang-28.5.0.11-debian-bookworm-20261218-slim AS base
# bcrypt_elixir compiles a small C library.
RUN apt-get update && apt-get install -y --no-install-recommends build-essential && rm -rf /var/lib/apt/lists/*
RUN mix local.hex --force && mix local.rebar --force
WORKDIR /src
# Dependencies first: this layer is reused while the lock file does not change.
COPY mix.exs mix.lock ./
COPY config config
COPY apps/token_auth/mix.exs apps/token_auth/
COPY apps/service_a/mix.exs apps/service_a/
COPY apps/service_b/mix.exs apps/service_b/
COPY apps/integration/mix.exs apps/integration/
RUN mix deps.get

FROM base AS test
ENV MIX_ENV=test
RUN mix deps.compile
COPY . .
RUN mix compile --warnings-as-errors
CMD ["mix", "test"]

FROM base AS build
ENV MIX_ENV=prod
RUN mix deps.compile
COPY . .
ARG RELEASE
RUN mix release ${RELEASE} --path /release && ln -s ${RELEASE} /release/bin/server

FROM debian:bookworm-20261218-slim
RUN apt-get update && apt-get install -y --no-install-recommends libstdc++6 libncurses6 openssl ca-certificates && rm -rf /var/lib/apt/lists/*
ENV LANG=C.UTF-8
WORKDIR /app
COPY --from=build /release ./
USER nobody
CMD ["bin/server", "start"]
