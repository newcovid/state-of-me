FROM node:22-alpine AS web-builder
WORKDIR /src/web
COPY web/package.json web/package-lock.json ./
RUN npm ci
COPY web/ ./
RUN npm run build

FROM python:3.13-slim
WORKDIR /app
COPY server/requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir -r requirements.txt \
    && if [ -f /etc/ca-certificates.conf ]; then \
         sed -i -E 's|^(mozilla/(emSign_.*\|Comodo_AAA_Services_root)\.crt)$|!\1|' /etc/ca-certificates.conf \
         && update-ca-certificates --fresh; \
       fi
COPY VERSION /app/VERSION
COPY spec/ /app/spec/
COPY server/ /app/server/
COPY --from=web-builder /src/server/web/dist /app/server/web/dist
ENV SOM_DB=/data/state.db SOM_CONFIG=/config/config.json
USER 10001:10001
EXPOSE 8080
CMD ["uvicorn", "server.app:app", "--host", "0.0.0.0", "--port", "8080", "--no-access-log"]
