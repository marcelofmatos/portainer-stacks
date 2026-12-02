#!/usr/bin/env bash
# Testa as labels do Traefik do kong (variante standalone) num Traefik real:
#  - prefixos de API (/rest/v1/, /auth/v1/, /pg/...) NÃO passam pelo middleware do painel;
#  - "/" passa pelo middleware definido em SUPABASE_DASHBOARD_MIDDLEWARE;
#  - sem a variável, "/" usa o noop (painel acessível como antes).
# Imagens locais apenas: traefik:v3.6 e alpine:3. Backend falso = nc -ll do busybox (200 em qualquer path).
set -eu
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'docker compose -p rt-teste -f "$dir/compose.yml" down -v >/dev/null 2>&1; rm -rf "$dir"' EXIT
falhas=0
confere() { if [ "$3" = "$2" ]; then echo "ok    $1 ($3)"; else echo "FALHA $1: esperado $2, obtido $3"; falhas=$((falhas+1)); fi; }

monta() { # valor de SUPABASE_DASHBOARD_MIDDLEWARE ("" = não definir)
  export SUPABASE_API_FQDN=supabase.teste.local POSTGRES_PASSWORD=x JWT_SECRET=x ANON_KEY=x \
    SERVICE_ROLE_KEY=x DASHBOARD_USERNAME=x DASHBOARD_PASSWORD=x SECRET_KEY_BASE=x VAULT_ENC_KEY=x \
    LOGFLARE_API_KEY=x PROXY_NET=rt-web
  if [ -n "$1" ]; then export SUPABASE_DASHBOARD_MIDDLEWARE="$1"; else unset SUPABASE_DASHBOARD_MIDDLEWARE; fi
  labels=$(docker compose -f docker-compose.standalone.yml config --format json | python3 -c '
import json,sys
l=json.load(sys.stdin)["services"]["kong"]["labels"]
print("\n".join("      - " + json.dumps(k + "=" + v) for k, v in sorted(l.items()) if k.startswith("traefik.")))')
  cat > "$dir/compose.yml" <<EOF
name: rt-teste
services:
  traefik:
    image: traefik:v3.6
    command:
      - --providers.docker=true
      - --providers.docker.exposedByDefault=false
      - --providers.docker.network=rt-web
      - --providers.docker.constraints=Label(\`com.docker.compose.project\`,\`rt-teste\`)
      - --entrypoints.websecure.address=:8443
    ports: ["127.0.0.1:18443:8443"]
    volumes: ["/var/run/docker.sock:/var/run/docker.sock:ro"]
    networks: [rt-web]
  kong:
    image: alpine:3
    command: ["sh", "-c", "nc -ll -p 8000 -e sh -c \"printf 'HTTP/1.1 200 OK\\\\r\\\\nContent-Length: 2\\\\r\\\\nConnection: close\\\\r\\\\n\\\\r\\\\nok'\""]
    networks: [rt-web]
    labels:
$labels
      - "traefik.http.middlewares.teste-auth.ipallowlist.sourcerange=192.0.2.1/32"
networks:
  rt-web:
    name: rt-web
EOF
  docker compose -p rt-teste -f "$dir/compose.yml" up -d --force-recreate >/dev/null 2>&1
  for _ in $(seq 40); do [ "$(get /rest/v1/)" = 200 ] && break; sleep 1; done
}
get() { curl -sk -o /dev/null -w '%{http_code}' --max-time 5 --resolve supabase.teste.local:18443:127.0.0.1 "https://supabase.teste.local:18443$1"; }

monta teste-auth@docker
confere "painel / com middleware" 403 "$(get /)"
confere "painel /project/default com middleware" 403 "$(get /project/default)"
for p in /rest/v1/ /auth/v1/health /storage/v1/bucket /realtime/v1/websocket /functions/v1/x /graphql/v1 /analytics/v1/x /pg/tables; do
  confere "API $p sem middleware" 200 "$(get "$p")"
done

monta ""
confere "painel / sem SUPABASE_DASHBOARD_MIDDLEWARE (noop)" 200 "$(get /)"

[ "$falhas" -eq 0 ] && { echo "TODOS OK"; exit 0; }
echo "$falhas falha(s)"; exit 1
