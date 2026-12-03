# CS50 官方 codespace 镜像 + code-server（浏览器版 VS Code）
#
# cs50/codespace 就是 cs50.dev 背后用的镜像（clang/make 默认参数、libcs50、
# check50/style50/submit50、help50、CS50 的 VS Code 扩展 .vsix 都在里面），
# 但它本身不带编辑器——GitHub Codespaces 会把 VS Code 注入进去。
# 这里补上 code-server，让它能在自己的 VPS 上通过浏览器使用。
#
# 平时由 GitHub Actions 构建（.github/workflows/build.yml），它会把下面两个 ARG
# 固定成构建当时的具体版本，保证 amd64 / arm64 两个架构用的是同一份底包和 code-server。

ARG BASE_IMAGE=cs50/codespace:latest
FROM ${BASE_IMAGE}

USER root

# 管道里任何一步失败都让 build 失败（默认的 sh 只看最后一个命令：
# 下载 install.sh 失败时 `curl | sh` 照样返回成功）
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# 留空 = 安装最新版。CS50 扩展要求 VS Code >= 1.144，code-server 4.144+ 才满足，
# 所以不建议固定在旧版本。
ARG CODE_SERVER_VERSION=""

# 1) 安装 code-server（官方脚本，在 Ubuntu 上会装 .deb 到 /usr/lib/code-server）。
#    脚本会把下载的 .deb（约 270 MB）留在缓存目录里，这里指到临时目录并在同一层删掉，
#    否则每次更新 VPS 都要多拉这 270 MB
# 2) CS50 的 `code` 命令包装器会在 PATH 里找 remote-cli 目录下的 `code`，
#    而 code-server 只提供 `code-server`，补一个同名链接，`code hello.c` 才能用
RUN curl -fsSL https://code-server.dev/install.sh \
      | XDG_CACHE_HOME=/tmp/code-server-install \
        sh -s -- ${CODE_SERVER_VERSION:+--version "$CODE_SERVER_VERSION"} && \
    rm -rf /tmp/code-server-install && \
    ln -s code-server /usr/lib/code-server/lib/vscode/bin/remote-cli/code

# 扩展装在镜像里（不放进数据卷），升级时重新 build 即可整体更新
ENV EXTENSIONS_DIR=/opt/code-server/extensions
RUN mkdir -p "$EXTENSIONS_DIR" && \
    # CS50 自己的扩展（镜像自带 .vsix）；装不上就让 build 失败，方便发现版本不兼容
    for vsix in /opt/cs50/extensions/*.vsix; do \
        code-server --extensions-dir "$EXTENSIONS_DIR" --install-extension "$vsix" || exit 1; \
    done && \
    # cs50.dev 同款扩展里 Open VSX 上能找到的部分；找不到就跳过，不影响 build
    # （ms-vscode.cpptools、Live Share 等微软扩展只授权给官方 VS Code，Open VSX 上没有；
    #   inferrinizzard.prettier-sql-vscode 也不在 Open VSX 上）
    for ext in \
        ms-python.python \
        ms-python.autopep8 \
        ms-vscode.hexeditor \
        github.github-vscode-theme \
        mathematic.vscode-pdf \
        ms-ceintl.vscode-language-pack-zh-hans \
    ; do \
        code-server --extensions-dir "$EXTENSIONS_DIR" --install-extension "$ext" \
            || echo "!! 跳过扩展 $ext"; \
    done && \
    chown -R ubuntu:ubuntu /opt/code-server && \
    # 构建时以 root 运行 code-server 留下的东西：扩展下载缓存（CachedExtensionVSIXs）、
    # 日志、自动生成的 config.yaml（含一个随机密码）。运行时用的是 ubuntu 用户自己的目录，这些都用不到
    rm -rf /root/.local/share/code-server /root/.config/code-server

# CS50 的 VS Code 设置（从 cs50/codespace 的 devcontainer.json 提取）
COPY settings.json /opt/cs50-selfhost/settings.json
COPY entrypoint.sh /opt/cs50-selfhost/entrypoint.sh
RUN chmod a+rx /opt/cs50-selfhost/entrypoint.sh && \
    # CS50 的 shell 配置用 /workspaces/<唯一的子目录> 作为工作区
    mkdir -p /workspaces/cs50 /home/ubuntu && \
    chown ubuntu:ubuntu /workspaces /workspaces/cs50 /home/ubuntu

USER ubuntu
WORKDIR /workspaces/cs50

# 容器内 code-server 端口。避开 CS50 会用到的 5000/8080/8082/5900/6081/8787
EXPOSE 8888

ENTRYPOINT ["/opt/cs50-selfhost/entrypoint.sh"]
