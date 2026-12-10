#!/bin/bash
# 把 pottery MCP 伺服器加進 Claude 桌面 App 的設定（會先備份原本的設定檔）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CONFIG="$HOME/Library/Application Support/Claude/claude_desktop_config.json"
mkdir -p "$(dirname "$CONFIG")"
if [ -f "$CONFIG" ]; then
  cp "$CONFIG" "$CONFIG.bak-$(date +%Y%m%d%H%M%S)"
  echo "已備份原本的設定檔"
fi
/usr/bin/python3 - "$CONFIG" "$ROOT" <<'PY'
import json, os, sys
config, root = sys.argv[1], sys.argv[2]
data = {}
if os.path.exists(config) and os.path.getsize(config) > 0:
    with open(config) as f:
        data = json.load(f)
data.setdefault("mcpServers", {})["pottery"] = {
    "command": "/usr/bin/python3",
    "args": [os.path.join(root, "tools", "mcp", "server.py")],
}
with open(config, "w") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write("\n")
print("已加入 pottery 伺服器：", config)
PY
echo "請完全結束 Claude 桌面 App（⌘Q）再重新打開，然後開一個新對話。"
