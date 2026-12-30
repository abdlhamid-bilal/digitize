# Your own AI server

The step-by-step guide for users is in `assets/guide_en.json` (German: `guide_de.json`). The app shows it under Settings → AI → Own server.

- `setup.sh` sets up Ubuntu or Debian completely (user `digitize`, Claude Code, service `digitize-ai`, Caddy) and prints address and access code. Safe to run repeatedly.
- `digitize_server.py` is the service: images and text in, JSON out. It stores nothing.
- `tool/server_command.py` packs both into the single command the app offers for copying.

The server uses your own Claude subscription and is meant for your personal use only.

## With an existing web server
The script leaves it unchanged. Forward the domain to `http://127.0.0.1:8772` yourself and run the script again.

## Settings
In `/opt/digitize/.env`, then `systemctl restart digitize-ai`:

| Line | Meaning |
|---|---|
| `DIGITIZE_TOKEN=…` | access code |
| `DIGITIZE_MODEL=opus` | another Claude model, default `sonnet` |
| `DIGITIZE_EFFORT=medium` | `low`, `medium`, `high`, `max`; default `medium` |
| `DIGITIZE_FALLBACK_MODEL=…` | fallback model through the `agy` CLI when the Claude limit is used up, off by default |
| `DIGITIZE_MAX_PER_DAY=50` | maximum AI requests per day, default 100 |

Log: `journalctl -u digitize-ai -n 50`
