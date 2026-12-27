FROM hexpm/elixir:1.20.5-erlang-28.5.0.11-debian-bookworm-20261218-slim AS base
# bcrypt_elixir compiles a small C library.
RUN apt-get update && apt-get install -y --no-install-recommends build-essential && rm -rf /var/lib/apt/lists/*
RUN mix local.hex --force && mix local.rebar --force
WORKDIR /src
