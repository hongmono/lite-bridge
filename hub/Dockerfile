FROM oven/bun:1.3.5-alpine
WORKDIR /app
COPY package.json tsconfig.json ./
COPY src ./src
ENV LITEBRIDGE_HOST=0.0.0.0 LITEBRIDGE_PORT=18420 LITEBRIDGE_DATA_DIR=/data
RUN mkdir -p /data && chown bun:bun /data
USER bun
VOLUME /data
EXPOSE 18420/tcp 18420/udp
ENTRYPOINT ["bun", "src/main.ts"]
CMD ["serve"]
