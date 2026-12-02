# supabase — Supabase self-hosted (Docker Swarm)

**Supabase** (backend Postgres + Auth + REST/GraphQL + Realtime + Storage + Edge Functions +
Studio) publicado via Traefik v3 com TLS. **Apenas o Kong** é exposto (API + Studio); os
demais serviços ficam só na rede interna.

> ⚠️ **ADAPTAÇÃO best-effort do compose oficial** (github.com/supabase/supabase, pasta `docker/`)
> para **Docker Swarm**. O upstream foi feito para `docker compose` (v2). Em Swarm, o `depends_on`
> com `condition: service_healthy` e os `healthcheck` **não são honrados do mesmo jeito**: a ordem
> de inicialização é best-effort e alguns containers podem reiniciar algumas vezes no primeiro
> deploy até o `db`/`analytics` ficarem prontos (todos têm restart automático). Alguns recursos
> (coleta de logs pelo `vector`, social login, S3 backend, pooler/Supavisor) podem exigir ajustes
> adicionais. Para produção crítica, avalie o serviço gerenciado.

## Componentes

| Serviço | Imagem | Papel | Exposto |
|---|---|---|---|
| `studio` | `supabase/studio` | Dashboard web | via Kong em `/` (basic-auth), sem router próprio |
| `kong` | `kong` | API gateway (entrada da API e do Studio) | sim (Traefik, `SUPABASE_API_FQDN`) |
| `auth` | `supabase/gotrue` | Autenticação (JWT, e-mail, OAuth) | interno |
| `rest` | `postgrest/postgrest` | API REST/GraphQL automática | interno |
| `realtime` | `supabase/realtime` | Subscriptions websocket | interno |
| `storage` | `supabase/storage-api` | API de arquivos (+ transformação de imagem) | interno |
| `imgproxy` | `darthsim/imgproxy` | Processamento de imagens | interno |
| `meta` | `supabase/postgres-meta` | Introspecção do banco (usado pelo Studio) | interno |
| `functions` | `supabase/edge-runtime` | Edge Functions (Deno) | interno |
| `analytics` | `supabase/logflare` | Backend de logs/analytics | interno |
| `vector` | `timberio/vector` | Coletor de logs dos containers | interno |
| `db` | `supabase/postgres` | PostgreSQL (com pgvector) | interno |

## Arquitetura

```mermaid
flowchart LR
    usuario((Usuário)) -->|HTTPS SUPABASE_API_FQDN| traefik[Traefik · web]
    traefik --> kong[kong · gateway]
    kong -->|/ · basic-auth| studio[studio]
    kong --> auth[auth · GoTrue]
    kong --> rest[rest · PostgREST]
    kong --> storage[storage]
    kong --> functions[functions · edge]
    kong --> realtime[realtime]
    studio --> meta[meta]
    auth --> db[(db · Postgres)]
    rest --> db
    storage --> db
    realtime --> db
    meta --> db
    functions --> db
    analytics[analytics] --> db
    storage --> imgproxy[imgproxy]
    vector[vector] --> analytics
```

## Variáveis de ambiente

### Segredos (obrigatórios — sem default)
| Variável | Obrigatória | Default | Descrição |
|---|---|---|---|
| `POSTGRES_PASSWORD` | sim | — | senha do PostgreSQL (usada por todos os serviços) |
| `JWT_SECRET` | sim | — | segredo HS256 dos JWTs (mín. 32 chars) |
| `ANON_KEY` | sim | — | JWT da role `anon` (gerado a partir do `JWT_SECRET`) |
| `SERVICE_ROLE_KEY` | sim | — | JWT da role `service_role` (gerado a partir do `JWT_SECRET`) |
| `DASHBOARD_USERNAME` | sim | — | usuário do basic-auth do Studio (no Kong) |
| `DASHBOARD_PASSWORD` | sim | — | senha do basic-auth do Studio (no Kong) |
| `SECRET_KEY_BASE` | sim | — | chave de sessão do `realtime` (Elixir, 64 chars) |
| `VAULT_ENC_KEY` | sim | — | chave de criptografia do Vault (32 chars) |
| `LOGFLARE_API_KEY` | sim | — | chave de API do `analytics`/`vector` |

### FQDNs / proxy
| Variável | Obrigatória | Default | Descrição |
|---|---|---|---|
| `SUPABASE_API_FQDN` | sim | — | domínio público do Kong: API e Studio (ex.: `supabase.exemplo.com`) |
| `PROXY_NET` | não | `web` | rede externa do Traefik |
| `SUPABASE_DASHBOARD_MIDDLEWARE` | não | `supabase-dashboard-noop` | middleware do Traefik aplicado só ao painel (`/`), ex.: `authelia@docker`. As rotas da API (`/rest/v1`, `/auth/v1`, `/storage/v1`, `/realtime/v1`, `/functions/v1`, `/graphql/v1`, `/analytics/v1`, `/pg`) usam o router `supabase-api`, sem ele |
| `SUPABASE_DASHBOARD_BASIC_AUTH` | não | `true` | `false` desliga o basic-auth do Kong no painel (as rotas da API continuam com `apikey`). **Só use `false` com `SUPABASE_DASHBOARD_MIDDLEWARE` apontando para outro login** (ex.: `authelia@docker`): sem os dois, o Studio fica aberto com acesso total ao banco |
| `SUPABASE_PUBLIC_URL` | não | `https://${SUPABASE_API_FQDN}` | URL pública da API (usada pelo Studio) |
| `API_EXTERNAL_URL` | não | `https://${SUPABASE_API_FQDN}` | URL externa da API (usada pelo Auth) |
| `SITE_URL` | não | `https://${SUPABASE_API_FQDN}` | URL do app para redirects do Auth |
| `ADDITIONAL_REDIRECT_URLS` | não | (vazio) | URLs adicionais de redirect do Auth |

### Banco / API
| Variável | Obrigatória | Default | Descrição |
|---|---|---|---|
| `POSTGRES_HOST` | não | `db` | host do PostgreSQL |
| `POSTGRES_DB` | não | `postgres` | nome do banco |
| `POSTGRES_PORT` | não | `5432` | porta do PostgreSQL |
| `PGRST_DB_SCHEMAS` | não | `public,storage,graphql_public` | schemas expostos pelo PostgREST |
| `JWT_EXPIRY` | não | `3600` | validade dos JWTs (segundos) |

### Studio / Auth / Storage / Functions
| Variável | Obrigatória | Default | Descrição |
|---|---|---|---|
| `STUDIO_DEFAULT_ORGANIZATION` | não | `Default Organization` | nome da org padrão |
| `STUDIO_DEFAULT_PROJECT` | não | `Default Project` | nome do projeto padrão |
| `DISABLE_SIGNUP` | não | `false` | desabilita cadastro de novos usuários |
| `ENABLE_EMAIL_SIGNUP` | não | `true` | habilita cadastro por e-mail |
| `ENABLE_EMAIL_AUTOCONFIRM` | não | `false` | confirma e-mail automaticamente |
| `ENABLE_ANONYMOUS_USERS` | não | `false` | habilita usuários anônimos |
| `ENABLE_PHONE_SIGNUP` | não | `true` | habilita cadastro por telefone |
| `ENABLE_PHONE_AUTOCONFIRM` | não | `true` | confirma telefone automaticamente |
| `SMTP_ADMIN_EMAIL` | não | `admin@example.com` | e-mail admin do mailer |
| `SMTP_HOST` | não | `supabase-mail` | host SMTP (troque por um real para enviar e-mail) |
| `SMTP_PORT` | não | `2500` | porta SMTP |
| `SMTP_USER` | não | `fake_mail_user` | usuário SMTP |
| `SMTP_PASS` | não | `fake_mail_password` | senha SMTP |
| `SMTP_SENDER_NAME` | não | `fake_sender` | nome do remetente |
| `STORAGE_FILE_SIZE_LIMIT` | não | `52428800` | limite de upload (bytes) |
| `IMGPROXY_ENABLE_WEBP_DETECTION` | não | `true` | habilita WebP no imgproxy |
| `FUNCTIONS_VERIFY_JWT` | não | `false` | exige JWT válido nas Edge Functions |
| `DOCKER_SOCKET_LOCATION` | não | `/var/run/docker.sock` | caminho do socket Docker (para o `vector`) |

### Tags de imagem (todas opcionais)
| Variável | Default |
|---|---|
| `STUDIO_IMAGE_TAG` | `20240422-5cf8f30` |
| `KONG_IMAGE_TAG` | `2.8.1` |
| `GOTRUE_IMAGE_TAG` | `v2.149.0` |
| `POSTGREST_IMAGE_TAG` | `v12.0.1` |
| `REALTIME_IMAGE_TAG` | `v2.28.32` |
| `STORAGE_IMAGE_TAG` | `v1.0.6` |
| `IMGPROXY_IMAGE_TAG` | `v3.8.0` |
| `POSTGRES_META_IMAGE_TAG` | `v0.80.0` |
| `EDGE_RUNTIME_IMAGE_TAG` | `v1.45.2` |
| `LOGFLARE_IMAGE_TAG` | `1.4.0` |
| `POSTGRES_IMAGE_TAG` | `15.1.1.41` |
| `VECTOR_IMAGE_TAG` | `0.28.1-alpine` |
| `WORKER_HOSTNAME` | (vazio) — hostname do worker para fixar `db`/`storage`/`imgproxy` em multi-worker |

## Pré-requisitos
- **Hardware mínimo:** 2 vCPU · 4 GB RAM · 40 GB disco
- **Hardware ideal:** 4 vCPU · 8 GB RAM · 80 GB disco
- Docker Swarm inicializado; stack `balancer` (Traefik) e rede `web` ativas.
- DNS de `SUPABASE_API_FQDN` apontando para o host.
- Arquivos de config em `./config/` (o Portainer clona o repo, então os caminhos relativos
  `./config/...` funcionam no deploy a partir de Git/App Template).

## Geração das chaves

**Nunca** use os valores de exemplo do Supabase em produção. Gere os seus:

1. **`JWT_SECRET`** — uma string aleatória com **no mínimo 32 caracteres**:
   ```bash
   openssl rand -hex 32
   ```
2. **`ANON_KEY`** e **`SERVICE_ROLE_KEY`** — são **JWTs HS256 assinados com o `JWT_SECRET`**, com
   payload `{"role":"anon"|"service_role","iss":"supabase","iat":...,"exp":...}`. Gere-os pela
   ferramenta oficial na doc da Supabase (seção *Self-Hosting → Generate API Keys*:
   <https://supabase.com/docs/guides/self-hosting/docker#generate-api-keys>) ou via `jwt`/script
   assinando com o seu `JWT_SECRET`. **As três chaves precisam ser coerentes entre si** (mesmo
   `JWT_SECRET`).
3. **`SECRET_KEY_BASE`** (realtime) — 64 chars:
   ```bash
   openssl rand -base64 64 | tr -d '\n' | cut -c1-64
   ```
4. **`VAULT_ENC_KEY`** — 32 chars:
   ```bash
   openssl rand -hex 16
   ```
5. **`POSTGRES_PASSWORD`**, **`DASHBOARD_PASSWORD`**, **`LOGFLARE_API_KEY`** — senhas/chaves
   aleatórias:
   ```bash
   openssl rand -hex 24
   ```
6. **`DASHBOARD_USERNAME`** — o usuário do basic-auth do Studio (ex.: `admin`).

## Uso
1. Deploy da stack `balancer` (Traefik) primeiro.
2. Suba a stack `supabase` informando as variáveis (no mínimo os 9 segredos + o FQDN).
3. Acesse o **Studio** em `https://SUPABASE_API_FQDN/` (login = `DASHBOARD_USERNAME` /
   `DASHBOARD_PASSWORD`, via basic-auth do Kong).
4. A **API** fica em `https://SUPABASE_API_FQDN` (REST: `/rest/v1/`, Auth: `/auth/v1/`,
   Realtime: `/realtime/v1/`, Storage: `/storage/v1/`, Functions: `/functions/v1/`).

Deploy manual (alternativa):
```bash
export SUPABASE_API_FQDN=supabase.exemplo.com
export POSTGRES_PASSWORD=... JWT_SECRET=... ANON_KEY=... SERVICE_ROLE_KEY=... \
       DASHBOARD_USERNAME=admin DASHBOARD_PASSWORD=... SECRET_KEY_BASE=... \
       VAULT_ENC_KEY=... LOGFLARE_API_KEY=...
docker stack deploy -c supabase/docker-compose.yml supabase
```

## Arquivos de config (`./config/`)
| Arquivo | Usado por | Observação |
|---|---|---|
| `config/kong.yml` | `kong` | rotas da API; usa placeholders `$SUPABASE_ANON_KEY`, `$DASHBOARD_USERNAME` etc. (expandidos no entrypoint) — **sem segredos reais** |
| `config/vector.yml` | `vector` | pipeline de logs → `analytics`; usa `${LOGFLARE_API_KEY}` |
| `config/db/*.sql` | `db` | scripts de init (roles, jwt, realtime/analytics schemas, webhooks) — leem `$POSTGRES_PASSWORD`/`$JWT_SECRET` do ambiente |
| `config/functions/main/index.ts` | `functions` | router padrão das Edge Functions |

## Troubleshooting
| Sintoma | Causa | Ação |
|---|---|---|
| 404/sem TLS no Studio ou API | serviço fora da `web` / DNS não aponta | conferir rede `web`, labels e DNS dos FQDNs |
| Studio carrega mas API falha | `kong` não subiu / `ANON_KEY` incoerente com `JWT_SECRET` | conferir logs do `kong` e regenerar as chaves a partir do mesmo `JWT_SECRET` |
| `auth`/`rest`/`storage` reiniciando no 1º deploy | `db`/`analytics` ainda inicializando (Swarm não honra `depends_on healthy`) | aguardar; o restart automático estabiliza após o `db` ficar pronto |
| Login do Studio rejeitado | basic-auth do Kong | usar `DASHBOARD_USERNAME`/`DASHBOARD_PASSWORD` |
| Painel com forward-auth (ex.: Authelia em `SUPABASE_DASHBOARD_MIDDLEWARE`) pede **dois logins**; `Kong Error: Invalid authentication credentials` ao digitar o usuário do provedor de login na janela do navegador; ou `401` com `realm="Authorization Required"` depois de digitar a senha do Kong | as duas camadas usam o cabeçalho `Authorization`: a janela do navegador é o basic-auth do Kong, e o Authelia ≥ 4.38 também tenta validar esse cabeçalho como credencial própria | com outro login na frente, desligar a senha do Kong: `SUPABASE_DASHBOARD_BASIC_AUTH=false` (a API segue com `apikey`). Para manter as duas camadas, configurar o Authelia para aceitar só o cookie (`server.endpoints.authz.forward-auth.authn_strategies: [{name: CookieSession}]`) |
| Mudou uma variável que vai para `configs:` (ex.: `SUPABASE_DASHBOARD_BASIC_AUTH`) ou o conteúdo de um `configs:`, fez *Update the stack* e nada mudou; o container segue com o *uptime* antigo | o Compose não recria o container quando só o conteúdo de um `configs:` muda, e no standalone o arquivo é copiado para dentro do container na criação | recriar só o serviço: remover o container (ex.: o do `kong`) e aplicar a stack de novo, ou `docker compose up -d --force-recreate kong`. Conferir com `docker exec <kong> grep -n enabled /home/kong/kong.yml` |
| *Pull and redeploy* sumiu da stack; mudanças novas do repositório não chegam | a stack foi editada no **editor** do Portainer, o que a desvincula do Git; o compose salvo é uma cópia daquele momento e pode ficar sem linhas que vieram depois no repo | comparar o compose da stack com o do repo antes de qualquer update e colar o do repo no editor; para voltar ao Git é preciso recriar a stack ligada ao repositório (derruba os containers no `compose down`; os volumes ficam) |
| Senhas de roles não batem | `roles.sql` roda só no **init** do volume novo | trocar `POSTGRES_PASSWORD` exige recriar o volume `db-data` (ou `ALTER USER` manual) |
| Logs vazios no Studio | `vector` roteia por `container_name` fixo; em Swarm os nomes têm sufixo de task | ajustar `config/vector.yml` (regras `router`) para os nomes reais, ou tolerar logs parciais |
| Standalone: `kong` com "error parsing declarative config", `vector` com "Is a directory", senhas de roles erradas | bind mount de `./config` num ambiente com agent: o Portainer CE clona o repo no servidor dele e o host cria diretórios vazios | a variante `docker-compose.standalone.yml` embute os arquivos em `configs:` (sem bind mount); ao mudar `./config/`, replicar lá |
| Kong com `upstream timed out` para IP público (ex.: `76.76.21.21:3000`) / `auth` preso conectando em `db.com:5432` | o host tem `search <dominio>` no `resolv.conf` e `db`/`studio`/`rest` viram `db.<dominio>`... | o standalone usa `dns_search: .` em todos os serviços; corrija também o `search` do host |
| `db` não inicia em multi-worker | volume local em outro nó | fixar `db` (e `storage`/`imgproxy`) via `WORKER_HOSTNAME` + constraint `node.hostname` |

## Segurança
- Os 9 segredos **não** ficam no repositório — passe-os como variáveis da stack no Portainer.
- O Studio **não tem login próprio** e, via `meta`, tem acesso total ao banco. Por isso ele não
  tem router no Traefik: só é alcançado pelo Kong (rota `dashboard` em `/`), atrás do basic-auth
  (`DASHBOARD_USERNAME`/`DASHBOARD_PASSWORD`). Para um login de verdade no painel, use forward-auth
  só no router do painel (`SUPABASE_DASHBOARD_MIDDLEWARE`, ex.: `authelia@docker`); aí a senha do
  Kong pode sair (`SUPABASE_DASHBOARD_BASIC_AUTH=false`). **Nunca** use `false` sem um middleware
  de login: o Studio fica aberto com acesso total ao banco.
- A porta do PostgreSQL **não** é publicada no host (acesso só pela rede interna `default`).
