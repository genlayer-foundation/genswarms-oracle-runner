# Build context: this repository. The libraries (genswarms-oracle, genswarms-genlayer,
# genswarms-evm, genswarms) are fetched from GitHub by `mix deps.get`.
#   docker build .        (compose.yml does the same)

FROM elixir:1.17 AS build
RUN apt-get update && apt-get install -y --no-install-recommends build-essential git && rm -rf /var/lib/apt/lists/*
ENV MIX_ENV=prod
WORKDIR /src
RUN mix local.hex --force && mix local.rebar --force
COPY . .
RUN rm -rf _build deps && mix deps.get --only prod && mix release

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates libstdc++6 openssl libncurses6 locales \
 && rm -rf /var/lib/apt/lists/* && sed -i 's/# en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen && locale-gen
ENV LANG=en_US.UTF-8 RUNNER_SWARM_FILE=/app/runner.swarm.exs SWARM_DATA_DIR=/data/swarms
WORKDIR /app
COPY --from=build /src/_build/prod/rel/oracle_runner ./
COPY --from=build /src/runner.swarm.exs ./runner.swarm.exs
RUN useradd --system --home /app runner && mkdir -p /data/swarms && chown -R runner /app /data
USER runner
EXPOSE 4000
HEALTHCHECK CMD curl -fsS http://localhost:4000/health || exit 1
CMD ["/app/bin/oracle_runner", "start"]
