#!/usr/bin/env bash
# Testa SUPABASE_DASHBOARD_BASIC_AUTH no Kong real (variante standalone):
#  - padrão (true): "/" (painel) exige o basic-auth do Kong -> 401;
#  - false: "/" passa sem credencial (sem Studio no teste: 502/503, nunca 401);
#  - nos dois casos a API continua exigindo apikey (/rest/v1/ sem apikey -> 401).
# Usa a config do Kong embutida no próprio compose e o mesmo entrypoint do serviço.
set -eu
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
nome=kong-dash-teste
trap 'docker rm -f "$nome" >/dev/null 2>&1; rm -rf "$dir"' EXIT
falhas=0
confere() { if [ "$3" = "$2" ]; then echo "ok    $1 ($3)"; else echo "FALHA $1: esperado $2, obtido $3"; falhas=$((falhas+1)); fi; }

export SUPABASE_API_FQDN=supabase.teste.local POSTGRES_PASSWORD=x JWT_SECRET=x ANON_KEY=anon \
  SERVICE_ROLE_KEY=service DASHBOARD_USERNAME=painel DASHBOARD_PASSWORD=segredo SECRET_KEY_BASE=x \
  VAULT_ENC_KEY=x LOGFLARE_API_KEY=x PROXY_NET=web

sobe() { # valor de SUPABASE_DASHBOARD_BASIC_AUTH ("" = não definir)
  if [ -n "$1" ]; then export SUPABASE_DASHBOARD_BASIC_AUTH="$1"; else unset SUPABASE_DASHBOARD_BASIC_AUTH; fi
  docker compose -f docker-compose.standalone.yml config --format json > "$dir/c.json"
  python3 - "$dir" <<'PY'
import json, sys
d = sys.argv[1]
c = json.load(open(f"{d}/c.json"))
# `compose config` devolve o `$$` ainda escapado; no deploy o Compose o converte em `$`.
un = lambda s: s.replace("$$", "$")
open(f"{d}/temp.yml", "w").write(un(c["configs"]["kong"]["content"]))
k = c["services"]["kong"]
open(f"{d}/env", "w").write("".join(f"{a}={b}\n" for a, b in k["environment"].items()))
open(f"{d}/entrypoint", "w").write(un(k["entrypoint"][-1]))
PY
  docker rm -f "$nome" >/dev/null 2>&1 || true
  docker run -d --name "$nome" --env-file "$dir/env" -v "$dir/temp.yml:/home/kong/temp.yml:ro" \
    -p 127.0.0.1:18000:8000 --entrypoint bash kong:2.8.1 -c "$(cat "$dir/entrypoint")" >/dev/null
  for _ in $(seq 40); do
    [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:18000/rest/v1/)" = 401 ] && return 0
    sleep 1
  done
  echo "Kong não subiu:"; docker logs "$nome" 2>&1 | tail -20; exit 1
}
get() { curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$@"; }
sem_401() { c=$(get "$1"); case "$c" in 401) echo 401 ;; *) echo "passou" ;; esac; }

sobe ""
confere "padrão: painel sem credencial" 401 "$(get http://127.0.0.1:18000/)"
confere "padrão: painel com credencial do Kong" passou "$(c=$(get -u painel:segredo http://127.0.0.1:18000/); [ "$c" != 401 ] && echo passou || echo 401)"
confere "padrão: API sem apikey" 401 "$(get http://127.0.0.1:18000/rest/v1/)"

sobe false
confere "false: painel sem credencial" passou "$(sem_401 http://127.0.0.1:18000/)"
confere "false: API sem apikey" 401 "$(get http://127.0.0.1:18000/rest/v1/)"

[ "$falhas" -eq 0 ] && { echo "TODOS OK"; exit 0; }
echo "$falhas falha(s)"; exit 1
