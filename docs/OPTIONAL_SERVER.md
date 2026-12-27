# Servidor opcional

O backend Java, a web Vue e `compose.beta.yml` permanecem para desenvolvimento,
debug do contrato legado, app Umamusume e uma possível sincronização futura.
Eles não são necessários para abrir ou usar o Training App padrão.

## Backend local legado

Requisitos: Java 21 e Maven 3.9+.

```bash
cd backend
mvn spring-boot:run
```

A API fica em `http://localhost:8080/api`. O perfil `dev` usa H2 persistente em
`backend/data`; `test` usa H2 em memória; `prod` usa PostgreSQL e Flyway.

## Smoke test com PostgreSQL

O CI do backend monta o JAR, inicia o perfil `prod` localmente e aplica as
migrações Flyway existentes a um PostgreSQL 17 descartável. O teste confere
`/api/health`, a exigência de token e a escrita e leitura de um plano semanal
com um exercício sintético. Se falhar, o job do backend falha. Nada é publicado
nem muda na execução offline do app.

Para repetir a partir da raiz, use JDK 21, Maven 3.9+, Docker ativo, Bash, curl e jq:

```bash
(
  set -e
  pg=$(docker run --rm -d -p 127.0.0.1:55432:5432 \
    -e POSTGRES_DB=training_smoke -e POSTGRES_USER=training_smoke \
    -e POSTGRES_PASSWORD=training-smoke-password postgres:17-alpine)
  trap 'docker stop "$pg" >/dev/null' EXIT
  (cd backend && mvn -B clean verify)
  # O script encerra o backend ao terminar e mostra seu log se houver falha.
  bash backend/scripts/smoke-postgres.sh
)
```

Use somente um banco descartável e vazio. Se a porta da API já estiver em uso,
defina `SMOKE_HTTP_PORT`; se publicar o PostgreSQL em outra porta, ajuste
`SMOKE_POSTGRES_PORT` para a mesma porta. Os valores acima são apenas para testes.

## Web de debug

```bash
cd web
npm ci
npm run dev
```

O Vite encaminha `/api` ao backend local. A web continua sendo um cliente do
servidor e não representa a arquitetura offline do app padrão.

## Docker beta legado

```bash
docker compose --env-file .env.beta -f compose.beta.yml up -d --build
```

Defina senhas e token somente em `.env.beta`, nunca no Git. Wger é desativado
por padrão e não participa do bootstrap ou CI do app local-only.
