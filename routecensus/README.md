# routecensus — inventário de rotas do Traefik

Lê as APIs de uma ou mais instâncias **Traefik** (v1, v2 ou v3) e mostra, numa página, todos os
domínios publicados: em qual instância, qual router, se o **certificado** foi emitido (e quando vence)
e qual é o **provedor DNS** de cada domínio. Código e imagem: [marcelofmatos/routecensus](https://github.com/marcelofmatos/routecensus).

Sem estado em disco — a última varredura fica em memória (reinício = nova varredura).

## Arquitetura

```mermaid
flowchart LR
    user((Usuário)) -->|HTTPS| traefik[Traefik · web]
    traefik -.->|forward-auth · authelia@swarm| authelia[authelia]
    traefik -->|ROUTECENSUS_FQDN · 3000| app[app]
    app -->|HTTPS + Basic Auth · API| inst[Instâncias Traefik monitoradas]
    app -->|TLS 443 no IP da instância · SNI = domínio| inst
    app -->|DNS 53| dns[(DNS_SERVERS)]
```

## Variáveis de ambiente

| Variável | Obrigatória | Default | Descrição |
|---|---|---|---|
| `ROUTECENSUS_FQDN` | sim | — | Domínio público, ex.: `routes.exemplo.com` |
| `ROUTECENSUS_AUTH_MIDDLEWARE` | sim | — | Middleware de autenticação do Traefik, ex.: `authelia@swarm` (ou um `basicAuth` seu). Sem valor, o default `auth-required-not-configured` não existe e o Traefik desativa o router (404) |
| `TRAEFIK_INSTANCES` | sim | — | `nome=url_base` separados por vírgula (url da API/dashboard, sem `/dashboard`) |
| `TRAEFIK_USER` | sim | — | Usuário Basic Auth da API (vale para todas as instâncias) |
| `TRAEFIK_PASSWORD` | sim | — | Senha Basic Auth da API (segredo) |
| `DNS_SERVERS` | não | `1.1.1.1,8.8.8.8` | Resolvers para NS/A/AAAA/CNAME |
| `REFRESH_MINUTES` | não | `30` | Revarredura automática (0 = só manual) |
| `CERT_WARN_DAYS` | não | `15` | Dias para marcar o certificado como "expirando" |
| `AUTH_LOGOUT_URL` | não | vazio | Link "Sair" no cabeçalho, ex.: `https://auth.exemplo.com/logout` |
| `ROUTECENSUS_IMAGE_TAG` | não | `latest` | Tag da imagem (SemVer para fixar versão) |
| `ROUTECENSUS_EXTERNAL_PORT` | não | `8172` | Porta do acesso direto (bloco `ports:` comentado) |
| `PROXY_NET` | não | `web` | Rede do proxy |

**Credencial por instância:** `TRAEFIK_<NOME>_USER` / `TRAEFIK_<NOME>_PASSWORD` (nome da instância em
maiúsculas) sobrescrevem a padrão. Como o Swarm só repassa as variáveis listadas, acrescente-as no
bloco `environment` do compose (há um exemplo comentado).

**Instância no mesmo cluster (2.4.0+):** de dentro do cluster, o IP público do próprio Traefik costuma não
responder (sem *hairpin NAT*). Aponte essa instância pela API interna (ex.: `edge=http://balancer_traefik:8080`,
com `--api.insecure`) e informe `TRAEFIK_<NOME>_PUBLIC_URL` (endereço público exibido no card; o IP público sai
do DNS dele) e, se preciso, `TRAEFIK_<NOME>_PUBLIC_IP`. O teste de certificado vai pelo endereço interno.
Também precisam constar no bloco `environment` (exemplo comentado).

> **Acesso direto (`ports:`)**: HTTP sem TLS e **sem forward-auth** — só para diagnóstico em rede confiável.

## Pré-requisitos

- Rede `web` com o Traefik v3 (stack `balancer`) e DNS do `ROUTECENSUS_FQDN` apontando para o host.
- API de cada instância monitorada acessível a partir do nó (em geral `https://traefik.<host>` com Basic Auth).
- **Autenticação (obrigatória):** o app não tem login próprio e expõe o inventário de domínios, por isso o
  router **sempre** passa por `ROUTECENSUS_AUTH_MIDDLEWARE` — sem valor, o default é um middleware inexistente e o Traefik desativa o router (falha fechado; um valor vazio deixaria o router aberto).
  Com a stack `authelia`: `ROUTECENSUS_AUTH_MIDDLEWARE=authelia@swarm` e `AUTH_LOGOUT_URL`. O Authelia precisa de uma regra
  `access_control` para o `ROUTECENSUS_FQDN` e de repassar `Remote-User`, `Remote-Name`, `Remote-Email`,
  `Remote-Groups` (`authResponseHeaders`) — o cabeçalho mostra "Logado como" e o link Sair.

## Uso

1. No Portainer: **App Templates → routecensus**, preencha o formulário e faça o deploy.
2. Abra `https://<ROUTECENSUS_FQDN>` — a primeira varredura leva alguns segundos.
3. Filtre por instância, status do certificado, provedor DNS ou destino do DNS; **Atualizar** refaz a varredura.

Via `docker compose` (fora do Portainer): `cp .env.example .env`, preencha e
`docker compose -f docker-compose.standalone.yml up -d`.

## Troubleshooting

| Sintoma | Causa | Ação |
|---|---|---|
| Instância "sem acesso" | API respondeu 401/403 | conferir `TRAEFIK_USER`/`TRAEFIK_PASSWORD` (ou a credencial por instância) |
| Instância "offline" | URL da API errada ou inacessível do nó | testar `curl <url>/api/version` de dentro do container |
| Todos os certificados da **própria** instância com "erro" | o app roda atrás desse mesmo Traefik e a rede não faz *hairpin NAT* (o nó não alcança o próprio IP público) | apontar a instância pela API interna + `TRAEFIK_<NOME>_PUBLIC_URL` (ver "Instância no mesmo cluster") |
| Card mostra o nome interno (`balancer_traefik`) e "IP não resolvido" | instância apontada pela URL interna sem endereço público | definir `TRAEFIK_<NOME>_PUBLIC_URL` (imagem 2.4.0+) |
| Provedor DNS "—" | NS não resolvidos pelos `DNS_SERVERS` | usar resolvers públicos (default) |
| Redirect em loop / 401 na API | sessão do forward-auth expirada | recarregar a página (o front reabre o login) |
