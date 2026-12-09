#!/usr/bin/env python3
"""製陶大師的 MCP 伺服器：讓 Claude 等 AI 工具直接建立、檢查、預覽、匯出作品。

只用 Python 內建模組（不必 pip install），透過 stdio 說 MCP（JSON-RPC 2.0，一行一則訊息）。
實際的工作都交給命令列工具 tools/pottery（它和 App 用同一份程式），這裡只負責轉接。

註冊方式見 docs/mcp.md。專案根目錄的 .mcp.json 已經設定好，用 Claude Code 打開這個專案就會問要不要啟用。
"""
import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
POTTERY = os.path.join(ROOT, "tools", "pottery")
GLB2USDZ = os.path.join(ROOT, "tools", "glb2usdz.sh")
FORMAT_DOC = os.path.join(ROOT, "docs", "pottery-format.md")
VIEWS = ["standard", "front", "side", "top", "solid"]
PROTOCOL_VERSIONS = ["2025-06-18", "2025-03-26", "2024-11-05"]

# 同一時間只跑一個命令列工具：第一次（或 Sources/ 改過之後）要先編譯，不能兩個一起編
tool_lock = threading.Lock()


def log(message):
    """stdout 是給 MCP 用的，訊息一律寫到 stderr"""
    print(message, file=sys.stderr, flush=True)


def resolve(path):
    """相對路徑一律從專案根目錄算起"""
    path = os.path.expanduser(path)
    return path if os.path.isabs(path) else os.path.join(ROOT, path)


def run(args, timeout=900):
    """執行命令列工具，回傳（成功與否, 輸出的文字）"""
    with tool_lock:
        try:
            result = subprocess.run(args, cwd=ROOT, capture_output=True, text=True, timeout=timeout)
        except subprocess.TimeoutExpired:
            return False, "逾時：%s" % " ".join(args)
        # 編譯時的提示（「編譯命令列工具…」）在 stderr，不必回傳；真的出錯時才附上
        output = result.stdout.strip()
        if result.returncode != 0 and result.stderr.strip():
            output = (output + "\n" + result.stderr.strip()[-3000:]).strip()
        return result.returncode == 0, output


def text(content, error=False):
    return {"content": [{"type": "text", "text": content}], "isError": error}


def png_content(path):
    with open(path, "rb") as f:
        return {"type": "image", "data": base64.b64encode(f.read()).decode("ascii"), "mimeType": "image/png"}


def as_list(value):
    return value if isinstance(value, list) else [value]


def render_one(path, view, size, out=None):
    """渲染一張預覽圖，回傳（成功與否, 訊息, PNG 路徑）。有 out 時先渲染到暫存資料夾再搬過去，不會蓋掉旁邊同名的 PNG"""
    pottery = resolve(path)
    out_dir = tempfile.mkdtemp(prefix="pottery-") if out else os.path.dirname(pottery)
    ok, output = run([POTTERY, "render", pottery, "-o", out_dir, "--view", view, "--size", str(size)])
    png = os.path.join(out_dir, os.path.splitext(os.path.basename(pottery))[0] + ".png")
    if ok and out and os.path.exists(png):
        target = resolve(out)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        shutil.move(png, target)
        shutil.rmtree(out_dir, ignore_errors=True)
        png = target
    return ok and os.path.exists(png), output, png


# MARK: 工具

def tool_format_guide(_):
    with open(FORMAT_DOC, encoding="utf-8") as f:
        return text(f.read())


def tool_validate(args):
    ok, output = run([POTTERY, "validate"] + [resolve(p) for p in as_list(args["paths"])])
    return text(output or "沒有找到 .pottery 檔", error=not ok)


def tool_create(args):
    path = resolve(args["path"])
    if not path.endswith(".pottery"):
        path += ".pottery"
    if os.path.exists(path) and not args.get("overwrite", False):
        return text("已經有 %s，要覆蓋請加 overwrite: true" % path, error=True)
    pottery = args["pottery"]
    if isinstance(pottery, str):
        try:
            pottery = json.loads(pottery)
        except ValueError as error:
            return text("pottery 不是正確的 JSON：%s" % error, error=True)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(pottery, f, ensure_ascii=False, indent=2)
    ok, normalized = run([POTTERY, "normalize", path])
    if not ok:
        return text("作品檔寫好了，但整理失敗（App 打不開）：\n" + normalized, error=True)
    _, summary = run([POTTERY, "validate", path])
    content = [{"type": "text", "text": normalized + "\n\n" + summary}]
    if args.get("render", True):
        ok, output, png = render_one(path, args.get("view", "standard"), args.get("size", 640))
        if ok:
            content.append({"type": "text", "text": "預覽圖：" + png})
            content.append(png_content(png))
        else:
            content.append({"type": "text", "text": "預覽圖渲染失敗：" + output})
    return {"content": content, "isError": False}


def tool_normalize(args):
    cmd = [POTTERY, "normalize"] + [resolve(p) for p in as_list(args["paths"])]
    if args.get("out_dir"):
        cmd += ["-o", resolve(args["out_dir"])]
    ok, output = run(cmd)
    return text(output, error=not ok)


def tool_render(args):
    view = args.get("view", "standard")
    if view not in VIEWS:
        return text("view 只能是 " + "、".join(VIEWS), error=True)
    ok, output, png = render_one(args["path"], view, args.get("size", 640), args.get("out"))
    if not ok:
        return text(output or "渲染失敗", error=True)
    return {"content": [{"type": "text", "text": "預覽圖：" + png}, png_content(png)], "isError": False}


def tool_export(args):
    cmd = [POTTERY, "export"] + [resolve(p) for p in as_list(args["paths"])]
    if args.get("out_dir"):
        cmd += ["-o", resolve(args["out_dir"])]
    if args.get("usdz", False):
        cmd.append("--usdz")
    ok, output = run(cmd, timeout=1800)
    return text(output, error=not ok)


def tool_convert_usdz(args):
    cmd = [GLB2USDZ] + [resolve(p) for p in as_list(args["paths"])]
    if args.get("out_dir"):
        cmd += ["-o", resolve(args["out_dir"])]
    ok, output = run(cmd, timeout=1800)
    return text(output, error=not ok)


PATHS = {"anyOf": [{"type": "string"}, {"type": "array", "items": {"type": "string"}}],
         "description": "檔案或資料夾（資料夾會處理裡面所有的檔案）；相對路徑從專案根目錄算起"}
VIEW = {"type": "string", "enum": VIEWS, "description": "相機角度：standard 是 App 剛開啟時的角度（壺嘴在右）", "default": "standard"}
SIZE = {"type": "integer", "minimum": 64, "maximum": 2048, "description": "正方形預覽圖的邊長（像素）", "default": 640}
OUT_DIR = {"type": "string", "description": "輸出資料夾；省略時存在原檔旁邊"}

TOOLS = [
    {
        "name": "pottery_format_guide",
        "description": "讀 .pottery 作品檔的格式說明：單位（公尺）、座標、貝氏曲線錨點、每個欄位與配件的範圍、所有列舉值，"
                       "以及一把最精簡的茶壺範例。要建立或修改作品前先讀這份。",
        "inputSchema": {"type": "object", "properties": {}},
        "handler": tool_format_guide,
    },
    {
        "name": "create_pottery",
        "description": "建立一件新作品：寫入 .pottery，補上省略的欄位（normalize），檢查，並回傳預覽圖讓你看結果。"
                       "只要寫形狀（profile）和想要的配件、釉色、質感；看了預覽圖不滿意就改了再建一次（overwrite: true）。",
        "inputSchema": {
            "type": "object",
            "properties": {
                "path": {"type": "string", "description": "存檔位置，例如 works/茶壺.pottery（相對路徑從專案根目錄算起）"},
                "pottery": {"type": "object", "description": "作品內容（.pottery 的 JSON），格式見 pottery_format_guide"},
                "overwrite": {"type": "boolean", "default": False, "description": "已有同名檔案時覆蓋"},
                "render": {"type": "boolean", "default": True, "description": "回傳預覽圖"},
                "view": VIEW,
                "size": SIZE,
            },
            "required": ["path", "pottery"],
        },
        "handler": tool_create,
    },
    {
        "name": "validate_pottery",
        "description": "檢查作品檔：App 打不打得開、哪些數值超出範圍會被調整、哪些欄位不認得，並列出高度、最寬、釉色、配件等摘要。"
                       "給資料夾可以一次看很多件（例如 Resources/Examples 的 16 件經典範例、examples 的使用者作品）。",
        "inputSchema": {"type": "object", "properties": {"paths": PATHS}, "required": ["paths"]},
        "handler": tool_validate,
    },
    {
        "name": "normalize_pottery",
        "description": "把手寫或程式產生的作品檔整理成 App 讀得懂的標準格式：補上省略的欄位、由曲線算出 radii、數值夾回範圍內。"
                       "沒給 out_dir 時直接改寫原檔。",
        "inputSchema": {"type": "object", "properties": {"paths": PATHS, "out_dir": OUT_DIR}, "required": ["paths"]},
        "handler": tool_normalize,
    },
    {
        "name": "render_preview",
        "description": "渲染一件作品的預覽圖（PNG），看起來和 App 裡一樣（轉盤、燈光、材質），並把圖片回傳。",
        "inputSchema": {
            "type": "object",
            "properties": {
                "path": {"type": "string", "description": ".pottery 檔"},
                "view": VIEW,
                "size": SIZE,
                "out": {"type": "string", "description": "PNG 存檔位置；省略時存在 .pottery 旁邊（同檔名）"},
            },
            "required": ["path"],
        },
        "handler": tool_render,
    },
    {
        "name": "export_glb",
        "description": "把作品匯出成 .glb（和 App 的「匯出 3D 模型」相同），可以拖進 Blender；usdz: true 會再用 Blender 轉成 .usdz（給 AR 快速查看）。",
        "inputSchema": {
            "type": "object",
            "properties": {"paths": PATHS, "out_dir": OUT_DIR,
                           "usdz": {"type": "boolean", "default": False, "description": "再轉成 .usdz（需要安裝 Blender）"}},
            "required": ["paths"],
        },
        "handler": tool_export,
    },
    {
        "name": "convert_usdz",
        "description": "用 Blender（不開視窗）把 .glb 轉成 .usdz。",
        "inputSchema": {"type": "object", "properties": {"paths": PATHS, "out_dir": OUT_DIR}, "required": ["paths"]},
        "handler": tool_convert_usdz,
    },
]

INSTRUCTIONS = (
    "製陶大師（Pottery Master）的作品工具。作品檔 .pottery 是 JSON，長度單位是公尺。"
    "建立作品的流程：先用 pottery_format_guide 讀格式說明 → create_pottery 建立並看預覽圖 → 不滿意就修改重建 → "
    "export_glb 匯出 .glb／.usdz。參考作品在 Resources/Examples（經典範例）與 examples（使用者作品）。"
    "第一次使用時命令列工具要先編譯，約 1～2 分鐘。"
)


# MARK: JSON-RPC

def handle(message):
    method = message.get("method")
    params = message.get("params") or {}
    if method == "initialize":
        requested = params.get("protocolVersion")
        return {
            "protocolVersion": requested if requested in PROTOCOL_VERSIONS else PROTOCOL_VERSIONS[0],
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "pottery-master", "title": "製陶大師", "version": "1.0.0"},
            "instructions": INSTRUCTIONS,
        }
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": [{k: v for k, v in tool.items() if k != "handler"} for tool in TOOLS]}
    if method == "tools/call":
        name = params.get("name")
        tool = next((t for t in TOOLS if t["name"] == name), None)
        if tool is None:
            raise RPCError(-32602, "沒有這個工具：%s" % name)
        try:
            return tool["handler"](params.get("arguments") or {})
        except KeyError as error:
            return text("缺少參數：%s" % error, error=True)
        except Exception as error:  # 工具失敗回傳給 AI 看，不讓伺服器掛掉
            return text("執行失敗：%s" % error, error=True)
    raise RPCError(-32601, "不支援的方法：%s" % method)


class RPCError(Exception):
    def __init__(self, code, message):
        super().__init__(message)
        self.code = code


def send(payload):
    sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def prebuild():
    """啟動時先在背景把命令列工具編譯好，第一次呼叫工具就不用等那麼久"""
    ok, output = run([POTTERY, "help"])
    log("pottery 命令列工具%s" % ("已就緒" if ok else "編譯失敗：\n" + output))


def main():
    threading.Thread(target=prebuild, daemon=True).start()
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            message = json.loads(line)
        except ValueError:
            send({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "不是 JSON"}})
            continue
        if "id" not in message:  # 通知（例如 notifications/initialized）不用回覆
            continue
        try:
            send({"jsonrpc": "2.0", "id": message["id"], "result": handle(message)})
        except RPCError as error:
            send({"jsonrpc": "2.0", "id": message["id"], "error": {"code": error.code, "message": str(error)}})


if __name__ == "__main__":
    main()
