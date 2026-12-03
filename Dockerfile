# syntax=docker/dockerfile:1

# One image for both download_next and process_newer:
#
#   docker run --rm curvature-builder download_next
#   docker run --rm curvature-builder process_newer
#   docker run --rm curvature-builder process_places north-america/us/vermont
#
# See "Running in Docker" in README.md for the volumes it expects.
#
# Curvature and CurvatureSite are fetched from GitHub at the refs below. To
# build from local checkouts instead, override their stages:
#
#   docker build \
#     --build-context curvature=../curvature \
#     --build-context curvaturesite=../CurvatureSite \
#     -t curvature-builder .

ARG CURVATURE_REF=master
ARG CURVATURESITE_REF=master

FROM scratch AS curvature
ARG CURVATURE_REF
ADD https://github.com/adamfranco/curvature.git#${CURVATURE_REF} /

FROM scratch AS curvaturesite
ARG CURVATURESITE_REF
ADD https://github.com/adamfranco/CurvatureSite.git#${CURVATURESITE_REF} /

FROM composer:2 AS curvaturesite-deps
COPY --from=curvaturesite / /app
RUN composer install --working-dir=/app --no-dev --no-interaction --no-progress \
      --ignore-platform-reqs --optimize-autoloader

FROM debian:trixie-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      openssh-client \
      php-cli \
      python3 \
      python3-geojson \
      python3-mercantile \
      python3-msgpack \
      python3-psycopg2 \
      python3-pyosmium \
      rsync \
      wget \
      zip \
 && rm -rf /var/lib/apt/lists/*

COPY --from=curvature / /app/curvature
COPY --from=curvaturesite-deps /app /app/CurvatureSite
COPY bin /app/CurvatureBuilder/bin
COPY docker/config.php /app/CurvatureBuilder/config.php

# Run as the UID/GID that owns the data directories on the host. ssh, used
# by rsync, refuses to run as a UID with no user entry, so name it.
RUN groupadd --gid 1000 curvature \
 && useradd --uid 1000 --gid 1000 --home-dir /nonexistent --no-create-home \
      --shell /usr/sbin/nologin curvature \
 && mkdir -p /app/CurvatureBuilder/data /data/pbf /data/kml /data/scratch \
 && chown 1000:1000 /app/CurvatureBuilder/data /data/pbf /data/kml /data/scratch
USER 1000:1000

ENV PATH=/app/CurvatureBuilder/bin:$PATH
WORKDIR /app/CurvatureBuilder
VOLUME ["/app/CurvatureBuilder/data", "/data/pbf", "/data/kml", "/data/scratch"]
CMD ["download_next"]
