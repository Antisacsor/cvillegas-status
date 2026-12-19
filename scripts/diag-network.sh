#!/usr/bin/env bash
# Diagnóstico de red desde el runner de GitHub hacia el middle-end.
# Si el chequeo normal responde 200, imprime una línea y sale. Si falla, recoge evidencia
# para separar: DNS, conexión TCP a la IP (443/80), TLS/HTTP del vhost y la ruta de red.
# Siempre sale con 0 (no genera correos de "workflow fallido"); buscar la marca DIAG_FAIL.
HOST="${HOST:-middle-end.carminavillegas.com}"
CONTROL="${CONTROL:-https://www.carminavillegas.com/}"
now() { date -u +%FT%TZ; }
probe() { curl -sS -o /dev/null -m "${T:-15}" \
  -w 'code=%{http_code} dns=%{time_namelookup} tcp=%{time_connect} tls=%{time_appconnect} ttfb=%{time_starttransfer} total=%{time_total} ip=%{remote_ip}\n' "$@" 2>&1; }

RUNNER_IP=$(curl -s -m 5 https://api.ipify.org || echo "?")
IP="${IP:-$(getent ahostsv4 "$HOST" 2>/dev/null | awk '{print $1; exit}')}"
[ -z "$IP" ] && IP=$(dig +short "$HOST" A 2>/dev/null | tail -1)

R=$(probe "https://$HOST/health")
if echo "$R" | grep -q 'code=200'; then
  echo "$(now) OK runner=$RUNNER_IP $R"; exit 0
fi

echo "DIAG_FAIL $(now) runner_ip=$RUNNER_IP host=$HOST ip=$IP"
echo "--- /health:            $R"
echo "--- control (tienda):   $(probe "$CONTROL")"
echo "--- DNS 8.8.8.8:        $(dig +short +time=3 +tries=1 @8.8.8.8 "$HOST" A 2>&1 | tr '\n' ' ')"
echo "--- DNS dns.site5.com:  $(dig +short +time=3 +tries=1 @dns.site5.com "$HOST" A 2>&1 | tr '\n' ' ')"
for p in 443 80; do
  if timeout 8 bash -c "exec 3<>/dev/tcp/$IP/$p" 2>/dev/null; then echo "--- TCP $IP:$p  ABRE"; else echo "--- TCP $IP:$p  TIMEOUT/CERRADO"; fi
done
echo "--- reintentos TCP/443 cada 5 s (30 s):"
for i in 1 2 3 4 5 6; do
  if timeout 5 bash -c "exec 3<>/dev/tcp/$IP/443" 2>/dev/null; then r=ABRE; else r=FALLA; fi
  echo "    $(date -u +%T) $r"; sleep 5
done
echo "--- HTTP por IP :80:    $(T=8 probe "http://$IP/")"
echo "--- HTTPS por IP+SNI:   $(T=8 probe --resolve "$HOST:443:$IP" "https://$HOST/health")"
if [ -n "$GITHUB_ACTIONS" ]; then
  sudo apt-get install -y -qq traceroute mtr-tiny >/dev/null 2>&1
  echo "--- traceroute TCP/443:"; sudo traceroute -T -p 443 -n -w 2 -q 1 -m 18 "$IP" 2>&1 | tail -20
  echo "--- mtr TCP/443:";        sudo mtr -r -c 5 -T -P 443 -n "$IP" 2>&1 | tail -20
  echo "--- mtr TCP/80:";         sudo mtr -r -c 5 -T -P 80 -n "$IP" 2>&1 | tail -20
fi
exit 0
