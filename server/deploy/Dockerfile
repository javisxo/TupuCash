# Imagen del servidor de TupuCash. Se construye desde la raíz del repositorio:
#   docker build -f server/deploy/Dockerfile -t tupucash-server .
FROM dart:3.14 AS build
WORKDIR /src
COPY packages/core/pubspec.yaml packages/core/
COPY server/pubspec.yaml server/pubspec.lock server/
RUN cd server && dart pub get
COPY packages/core packages/core
COPY server server
RUN cd server && dart pub get --offline && dart build cli -t bin/tupucash_server.dart -o /out

FROM debian:bookworm-slim
RUN useradd --system --uid 1000 --home-dir /data tupucash && mkdir /data && chown tupucash /data
COPY --from=build /out/bundle /opt/tupucash
ENV TUPUCASH_DATA=/data TUPUCASH_PORT=8443
VOLUME /data
EXPOSE 8443
USER tupucash
ENTRYPOINT ["/opt/tupucash/bin/tupucash_server"]
CMD ["serve"]
