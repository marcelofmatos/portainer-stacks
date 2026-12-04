# vaultwarden — cofre de senhas (Bitwarden)

**Vaultwarden** — servidor leve de cofre de senhas, compatível com os apps e extensões oficiais do
**Bitwarden**. Publicado via Traefik v3 com TLS, em um único serviço (`app`, imagem
`vaultwarden/server`), com **SQLite** no volume `vaultwarden-data`.

## Arquitetura

```mermaid
flowchart LR
    cliente((Apps, extensões e web)) -->|HTTPS VAULTWARDEN_FQDN| traefik[Traefik · web]
    traefik -->|80 · web| app[app]
    app --> dados[(vaultwarden-data · SQLite, anexos e chaves)]
    app -.->|SMTP opcional| smtp[Servidor de e-mail]
    authelia[authelia] -.->|forward-auth só no /admin| traefik
    backrest[backrest] -.->|leitura do volume| dados
```

## Fluxo de acesso ao cofre

```mermaid
sequenceDiagram
    actor U as Usuário
    participant C as App ou extensão
    participant T as Traefik
    participant V as app
    participant D as SQLite
    U->>C: digita a senha mestra
    C->>C: deriva as chaves localmente
    C->>T: login com hash da senha via HTTPS
    T->>V: repassa com X-Real-IP
    V->>D: confere hash e 2FA
    V-->>C: token e cofre criptografado
    C->>C: descriptografa no dispositivo
```

## Variáveis de ambiente
| Variável | Obrigatória | Default | Descrição |
|---|---|---|---|
| `VAULTWARDEN_FQDN` | sim | — | domínio (ex.: `cofre.exemplo.com`); também vira `DOMAIN` |
| `SIGNUPS_ALLOWED` | não | `false` | cadastro aberto a qualquer um que acesse o domínio |
| `INVITATIONS_ALLOWED` | não | `true` | admins de organização convidam mesmo com o cadastro fechado |
| `ADMIN_TOKEN` | não | vazio | hash Argon2 do token do `/admin`; vazio desliga o painel |
| `SMTP_ENABLED` | não | `false` | liga o envio de e-mails; exige os `SMTP_*` preenchidos |
| `SMTP_HOST` / `SMTP_PORT` | não | vazio / `587` | servidor e porta |
| `SMTP_SECURITY` | não | `starttls` | `starttls`, `force_tls` ou `off` |
| `SMTP_FROM` | não | vazio | remetente |
| `SMTP_USERNAME` / `SMTP_PASSWORD` | não | vazio | credenciais |
| `SSO_ENABLED` | não | `false` | liga o login único via OpenID Connect (ver "Login único (SSO)") |
| `SSO_ONLY` | não | `false` | esconde o login por e-mail + senha mestra; ligue só depois de validar o SSO |
| `SSO_AUTHORITY` | não | vazio | URL do emissor OIDC, igual ao `issuer` de `/.well-known/openid-configuration` |
| `SSO_CLIENT_ID` / `SSO_CLIENT_SECRET` | não | vazio | credenciais do cliente cadastrado no provedor |
| `SSO_SCOPES` | não | `email profile offline_access` | escopos; `offline_access` traz o refresh token |
| `SSO_PKCE` | não | `true` | PKCE no fluxo de autorização |
| `SSO_SIGNUPS_MATCH_EMAIL` | não | `true` | no 1º login SSO, liga à conta existente com o mesmo e-mail |
| `TZ` | não | `America/Sao_Paulo` | fuso horário |
| `VAULTWARDEN_IMAGE_TAG` | não | `1.37.5` | versão da imagem |
| `PROXY_NET` | não | `web` | rede externa do proxy |
| `VAULTWARDEN_EXTERNAL_PORT` | não | `8170` | porta de acesso direto (bypass do Traefik), se descomentada |
| `VAULTWARDEN_ADMIN_MIDDLEWARE` | não | — | middleware do `/admin` (descomente o router no compose) |
| `WORKER_HOSTNAME` | não | — | nó do serviço (Swarm multi-worker; descomente o constraint) |

## Pré-requisitos
- **Hardware mínimo:** 1 vCPU · 128 MB RAM · 1 GB disco
- **Hardware ideal:** 1 vCPU · 512 MB RAM · 10 GB disco (conforme os anexos)
- Stack `balancer` (Traefik) + rede `web`; DNS de `VAULTWARDEN_FQDN` apontando para o host.
- Volume em **disco local**: SQLite em NFS/CIFS pode travar ou corromper.

## Uso
### Criar a primeira conta
1. Faça o deploy com `SIGNUPS_ALLOWED=true`.
2. Acesse `https://VAULTWARDEN_FQDN` **imediatamente** e crie a conta, com senha mestra longa.
3. Volte para `SIGNUPS_ALLOWED=false`, atualize a stack e ative o 2FA na conta.

Alternativa sem abrir o cadastro: ligue o `/admin`, convide o e-mail por lá e registre-se com ele.

Nos apps e extensões do Bitwarden, escolha **self-hosted** e informe `https://VAULTWARDEN_FQDN`.

### Ligar o /admin
Gere o hash e use a saída em `ADMIN_TOKEN` (o login no painel é com a senha digitada, não com o hash):

```bash
docker run --rm -it vaultwarden/server:1.37.5 /vaultwarden hash
```

- **Portainer (formulário):** cole o hash sem aspas.
- **Arquivo `.env`:** use aspas simples, `ADMIN_TOKEN='$argon2id$...'`, senão o `$` é interpolado.

Salvar configurações no `/admin` cria `/data/config.json`, que **passa a prevalecer sobre as envs** e
guarda a senha SMTP em texto puro. Para proteger o painel com forward-auth, descomente o router
`vaultwarden-admin`. Não aplique forward-auth ao domínio inteiro: quebra os apps e extensões.

### Login único (SSO)
O Vaultwarden aceita login por um provedor OpenID Connect (ex.: stack `authelia`, que pode buscar os
usuários num LDAP). A **senha mestra continua existindo**: o SSO só identifica a pessoa, e a senha
mestra é que abre o cofre, já que ele é criptografado no navegador.

1. Cadastre no provedor um cliente confidencial com PKCE (S256), escopos
   `openid email profile offline_access`, grants `authorization_code` + `refresh_token` e redirect
   `https://VAULTWARDEN_FQDN/identity/connect/oidc-signin`.
2. Preencha `SSO_AUTHORITY` (exatamente o `issuer` do provedor), `SSO_CLIENT_ID` e
   `SSO_CLIENT_SECRET`, ligue `SSO_ENABLED=true` e atualize a stack.
3. A tela de login ganha o botão **Usar login único**. O provedor precisa mandar o e-mail do usuário
   como verificado (`email_verified`), senão o primeiro login é recusado.
4. Depois de validar, `SSO_ONLY=true` tira o login por e-mail + senha mestra da tela.

O vínculo fica no par emissor + `sub` do provedor: trocar a URL do provedor quebra os vínculos.

### Acesso direto (sem Traefik)
Descomente o bloco `ports:` do compose para publicar a porta `8170` no host. O acesso é **HTTP sem
TLS** e não passa pelo forward-auth do `/admin`: restrinja a porta por firewall ou use-a só atrás de
outro proxy com HTTPS. O cofre web exige HTTPS no navegador (exceto em `localhost`).

### Backup
Não copie o `db.sqlite3` em uso. Gere antes uma cópia consistente, dentro do container:

```bash
docker exec <container> /vaultwarden backup   # cria /data/db_<data>_<hora>.sqlite3
```

Depois copie o volume (ex.: stack `backrest`, montado `:ro`), incluindo essa cópia, `attachments/`,
`sends/`, `rsa_key*` e `config.json`. Guarde o backup **criptografado** e a senha dele **fora** do
cofre. As cópias se acumulam em `/data`: apague as antigas.

### Restaurar
1. Pare o serviço e reponha os arquivos no volume.
2. Renomeie a cópia para `db.sqlite3` e **apague** `db.sqlite3-wal` e `db.sqlite3-shm`, se existirem.
3. Suba o serviço e confira o login. Teste a restauração antes de precisar dela.

### Atualizar
As versões trazem correções de segurança com frequência. Faça backup, leia as
[notas da versão](https://github.com/dani-garcia/vaultwarden/releases) e mude `VAULTWARDEN_IMAGE_TAG`.

## Troubleshooting
| Sintoma | Causa | Ação |
|---|---|---|
| Container sai com `Both SMTP_HOST and SMTP_FROM need to be set` | `SMTP_ENABLED=true` sem os dados | preencher os `SMTP_*` ou desligar |
| Container sai com erro de Argon2 no `ADMIN_TOKEN` | `$` do hash interpolado | aspas simples no `.env` |
| Env alterada não tem efeito | `config.json` prevalece | alterar no `/admin` ou remover a chave do arquivo |
| Cadastro recusado | `SIGNUPS_ALLOWED=false` | seguir "Criar a primeira conta" |
| Cofre vazio após redeploy | serviço foi para outro nó | fixar `WORKER_HOSTNAME` |
| Todos os acessos com o mesmo IP | Traefik atrás do ingress do Swarm | publicar as portas do Traefik em `mode: host` |
| 404 ou sem TLS | fora da `web` ou DNS errado | conferir rede, labels e DNS |
