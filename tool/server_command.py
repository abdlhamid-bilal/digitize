"""Packs server/setup.sh and the service into a single command (assets/server_command.txt).

This way the setup does not depend on a website the script is loaded from.
"""
import base64, gzip
from pathlib import Path
project = Path(__file__).parent.parent
script = (project / "server/setup.sh").read_text()
service = (project / "server/digitize_server.py").read_text().rstrip("\n")
assert script.count("@SERVICE@") == 1 and "DIGITIZE_END" not in service
data = base64.b64encode(gzip.compress(script.replace("@SERVICE@", service).encode(), mtime=0)).decode()
(project / "assets/server_command.txt").write_text(f"bash <(echo {data} | base64 -d | gunzip)")
