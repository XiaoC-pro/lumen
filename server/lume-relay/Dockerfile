# 用 Dart 官方镜像编译，再把单文件二进制塞进最小运行时镜像
FROM dart:stable AS build
WORKDIR /src
COPY lume_relay.dart ./
RUN dart compile exe lume_relay.dart -o /src/lume-relay

FROM debian:bookworm-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /src/lume-relay /usr/local/bin/lume-relay
EXPOSE 47830
ENV TZ=Asia/Shanghai
ENTRYPOINT ["/usr/local/bin/lume-relay"]
CMD ["--port", "47830", "--bind", "0.0.0.0"]
