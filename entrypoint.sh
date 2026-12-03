#!/bin/bash
set -euo pipefail

if [ -z "${PASSWORD:-}${HASHED_PASSWORD:-}" ]; then
    echo "请在 .env 里设置 PASSWORD（或 HASHED_PASSWORD）后再启动。" >&2
    exit 1
fi

# 挂载到宿主机的目录如果是 Docker 自动创建的，属主会是 root，容器里的 ubuntu 用户写不进去。
# 这里只修正挂载点本身的属主（不递归），之后新建的文件自然都属于 ubuntu。
for dir in /workspaces/cs50 "$HOME"; do
    if [ ! -w "$dir" ]; then
        sudo chown "$(id -u):$(id -g)" "$dir"
    fi
done

# 首次启动时写入 CS50 默认设置；之后你在界面里改的设置保存在 data/home 里，不会被覆盖
SETTINGS="$HOME/.local/share/code-server/User/settings.json"
if [ ! -f "$SETTINGS" ]; then
    mkdir -p "$(dirname "$SETTINGS")"
    cp /opt/cs50-selfhost/settings.json "$SETTINGS"
fi

# CS50 原本的创建后脚本：解压 glibc 源码给 gdb 用（非 Codespaces 环境下它只做这一步）
/opt/cs50/bin/postCreateCommand || true

args=(
    --bind-addr "0.0.0.0:${CODE_SERVER_PORT:-8888}"
    --auth password
    --extensions-dir "$EXTENSIONS_DIR"
    --disable-telemetry
    --disable-update-check
    --disable-workspace-trust
)

# 端口预览：设为 example.com 时，code-server 会把 5000.example.com 转到容器内的 5000 端口，
# 编辑器的 Ports 面板也会生成这种地址。未设置时只能用路径方式：https://域名/proxy/8080/
if [ -n "${CS50_DOMAIN:-}" ]; then
    args+=(--proxy-domain "$CS50_DOMAIN")
fi

exec code-server "${args[@]}" "$@" /workspaces/cs50
