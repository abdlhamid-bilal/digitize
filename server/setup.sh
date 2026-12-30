#!/usr/bin/env bash
# Sets up the AI server for Digitize on Ubuntu or Debian. Can be run as often as you like.
# tool/server_command.py packs it together with the service into a single command to copy.
set -euo pipefail
user=digitize dir=/opt/digitize port=8772
say() { printf '\n\033[1;32m%s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m%s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31m%s\033[0m\n' "$*"; exit 1; }

[ -x /usr/bin/apt-get ] || die "This script needs Ubuntu or Debian."
if [ "$(id -u)" = 0 ]; then root=(); else
  command -v sudo >/dev/null || die "Please log in as root."
  root=(sudo); sudo -v || die "Your user may not use sudo."
fi
as_user() { "${root[@]}" runuser -u "$user" -- env HOME="/home/$user" PATH="/home/$user/.local/bin:/usr/local/bin:/usr/bin:/bin" TERM="${TERM:-xterm}" "$@"; }

domain=${1:-}
[ -n "$domain" ] || read -rp "Your domain for the AI server (e.g. ai.example.com): " domain
domain=${domain#http*://}; domain=${domain%%/*}; domain=${domain,,}
[[ $domain =~ ^([a-z0-9-]+\.)+[a-z]{2,}$ ]] || die "“$domain” is not a valid domain. Please enter only the name, e.g. ai.example.com"

say "1/5 Required programs"
"${root[@]}" apt-get update -qq
"${root[@]}" env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl ca-certificates python3 openssl iproute2 >/dev/null
echo "Done."

say "2/5 Claude"
id "$user" >/dev/null 2>&1 || "${root[@]}" useradd --create-home --shell /bin/bash "$user"
cd /
as_user bash -c 'command -v claude' >/dev/null || as_user bash -c 'curl -fsSL https://claude.ai/install.sh | bash'
if ! as_user claude auth status >/dev/null 2>&1; then
  echo "Now you sign in with your Claude account."
  echo "Open the link that is about to appear in your browser. If the page shows a code, paste it here."
  as_user claude auth login || true
  as_user claude auth status >/dev/null 2>&1 || die "The sign-in did not work. Simply run the script again."
fi
as_user timeout 120 claude -p "Answer only with: ok" </dev/null >/dev/null || die "Claude does not answer. Check that your account has a subscription (Pro or Max) and run the script again."
echo "Claude is signed in and answering."

say "3/5 AI service"
"${root[@]}" install -d -o "$user" -g "$user" "$dir"
as_user tee "$dir/digitize_server.py" >/dev/null <<'DIGITIZE_END'
@SERVICE@
DIGITIZE_END
if ! "${root[@]}" test -s "$dir/.env"; then
  code=$(openssl rand -hex 10 | sed 's/.\{5\}/&-/g; s/-$//')
  as_user bash -c "umask 077; echo DIGITIZE_TOKEN=$code > $dir/.env"
fi
code=$("${root[@]}" sed -n 's/^DIGITIZE_TOKEN=//p' "$dir/.env")
"${root[@]}" tee /etc/systemd/system/digitize-ai.service >/dev/null <<EOT
[Unit]
Description=AI service for the Digitize app
After=network-online.target
Wants=network-online.target

[Service]
User=$user
Environment=HOME=/home/$user PATH=/home/$user/.local/bin:/usr/bin:/bin DIGITIZE_PORT=$port
EnvironmentFile=$dir/.env
ExecStart=/usr/bin/python3 $dir/digitize_server.py
Restart=always
RestartSec=5
NoNewPrivileges=yes
PrivateTmp=yes

[Install]
WantedBy=multi-user.target
EOT
"${root[@]}" systemctl daemon-reload
"${root[@]}" systemctl enable digitize-ai >/dev/null 2>&1
"${root[@]}" systemctl restart digitize-ai
# 400 means: the access code is right, there was just no letter in the request.
check() { curl -s -m 15 -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $code" -d '{}' "$1/v1/analyze" || true; }
for _ in $(seq 10); do [ "$(check http://127.0.0.1:$port)" = 400 ] && break; sleep 1; done
[ "$(check http://127.0.0.1:$port)" = 400 ] || die "The service does not start. Look at: journalctl -u digitize-ai -n 30"
echo "The service is running."

say "4/5 Domain and encryption"
busy=$("${root[@]}" ss -ltnpH '( sport = :80 or sport = :443 )' | grep -v '"caddy"' || true)
if [ -n "$busy" ]; then
  warn "A web server is already running here. It is left unchanged."
  warn "Forward https://$domain to http://127.0.0.1:$port there, then run the script again."
else
  command -v caddy >/dev/null || "${root[@]}" env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq caddy >/dev/null
  if ! grep -qF "$domain {" /etc/caddy/Caddyfile; then
    printf '\n%s {\n\treverse_proxy 127.0.0.1:%s\n}\n' "$domain" "$port" | "${root[@]}" tee -a /etc/caddy/Caddyfile >/dev/null
  fi
  "${root[@]}" systemctl enable caddy >/dev/null 2>&1 || true
  "${root[@]}" systemctl reload-or-restart caddy
  if command -v ufw >/dev/null && "${root[@]}" ufw status | grep -q "Status: active"; then
    "${root[@]}" ufw allow 80/tcp >/dev/null; "${root[@]}" ufw allow 443/tcp >/dev/null
  fi
  echo "Set up."
fi

say "5/5 Check from outside (can take a minute)"
ok=; for _ in $(seq "${DIGITIZE_TRIES:-12}"); do [ "$(check "https://$domain")" = 400 ] && { ok=1; break; }; sleep 5; done
if [ -n "$ok" ]; then say "All done! Enter this in the app:"; else
  here=$(curl -4 -fsS -m 10 https://api.ipify.org || true); there=$(getent ahostsv4 "$domain" | awk 'NR==1{print $1}' || true)
  warn "https://$domain is not reachable yet."
  if [ -z "$there" ]; then warn "The domain does not point anywhere yet. At your domain provider, create an A record for ${here:-the IP address of this server}."
  elif [ -n "$here" ] && [ "$there" != "$here" ]; then warn "The domain points to $there, but this server has $here. Change the A record at your domain provider."
  else warn "The domain is correct. Check that ports 80 and 443 are open in the firewall of your server provider."; fi
  warn "Then wait a few minutes and run the script again. Finished steps are kept."
  say "These details apply as soon as the domain is reachable:"
fi
printf '\n  Address:      %s\n  Access code:  %s\n\n' "$domain" "$code"
[ -n "$ok" ] || exit 1
