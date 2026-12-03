# CS50 自托管：cs50/codespace + code-server

在一台单独的 Debian x86 VPS 上，用一个专用域名，跑一份接近 cs50.dev 的环境：浏览器里的 VS Code，终端里是 CS50 官方镜像（`make` 默认参数、`libcs50`、`check50`、`style50`、`submit50`、help50 等都和 cs50.dev 一致）。

下文用 `example.com` 代表你的专用域名。

| 文件 | 作用 |
|---|---|
| `Dockerfile` | 以 `cs50/codespace:latest` 为底，装 code-server 和 CS50 扩展 |
| `entrypoint.sh` | 修正挂载目录属主、首次写入 CS50 编辑器设置，然后启动 code-server |
| `settings.json` | 从 CS50 官方 devcontainer.json 提取的 VS Code 设置 |
| `compose.yaml` / `.env.example` | 部署配置（项目名和容器名都是 `cs50`） |
| `.github/workflows/build.yml` | 在 GitHub Actions 上构建镜像，推到 ghcr.io，VPS 只负责拉取 |

镜像在 GitHub Actions 上构建，VPS 只拉成品，自己不再编译。amd64 和 arm64 各在自己的原生 runner 上构建（不用 QEMU 模拟），合并成一个多架构标签：x86 VPS 拉到 amd64，ARM VPS 拉到 arm64，同一份配置两种机器都能用。

## 地址规划

| 地址 | 打开后看到的 | CS50x 里什么时候用 |
|---|---|---|
| `https://example.com` | 编辑器本身 | 一直用 |
| `https://8080.example.com` | `http-server` 跑起来的静态网页 | 第 8 周 HTML / CSS / JavaScript |
| `https://5000.example.com` | `flask run` 跑起来的网站 | 第 9 周 Flask、最终项目 |
| `https://8082.example.com` | phpLiteAdmin（网页版 SQLite 查看器） | 可选，SQL 那周 |

所有地址在 NPM 里都转到同一个地方：code-server 的 8888 端口。code-server 看访问的是哪个域名再分流：根域名显示编辑器，`数字.example.com` 转到容器里对应的端口，而且要先登录。

## 和 cs50.dev 的差别

| 功能 | 状态 | 替代 |
|---|---|---|
| clang / make / libcs50 / check50 / style50 / submit50 | 可用 | — |
| `code hello.c` 打开文件 | 可用（Dockerfile 里补了 `code` 链接） | — |
| style50 / design50 扩展、端口预览、phpLiteAdmin | 可用 | — |
| Python、SQLite、Flask、http-server | 可用 | — |
| 编辑器里的 CS50 Duck（ddb50 / help50 按钮 / explain50） | **不可用**：需要 cs50.dev 登录后下发的 `CS50_TOKEN` | 网页版 [cs50.ai](https://cs50.ai) |
| `debug50`（C） | **不可用**：依赖微软 C/C++ 扩展，只授权给官方 VS Code，Open VSX 上没有 | 终端里 `gdb ./程序名`，或那几周临时用 cs50.dev |
| `debug50`（Python） | 应该可用（ms-python 在 Open VSX 上） | — |
| Live Share、GitDoc 自动备份 | 未安装 | 备份 `data/` 目录（见文末） |

## 部署

镜像压缩后约 1.7 GB（其中 cs50/codespace 底包约 1.4 GB），建议 VPS 至少 2 GB 内存、10 GB 以上空闲磁盘。

### 1. 推到 GitHub，构建镜像（在自己电脑上做）

```bash
git init -b main
git add .
git status                         # 确认没有 .env 和 data/（.gitignore 已排除），镜像里也不含密码
git commit -m "cs50 selfhost"
gh repo create cs50-selfhost --public --source . --push   # 或者在网页上建好仓库再 git push
```

push 后 Actions 会自动开始构建，几分钟后在仓库首页右侧的 Packages 里能看到 `cs50-selfhost`。之后什么时候会构建：

| 触发 | 行为 |
|---|---|
| push 到 main，且改了 `Dockerfile` / `entrypoint.sh` / `settings.json` 等构建文件 | 总是构建 |
| Actions 页面手动 Run workflow | 总是构建，顺便把 Open VSX 上的扩展刷新到最新版 |
| 每天北京时间 03:23 定时检查 | 只有 `cs50/codespace` 底包、code-server 新版本或构建文件变了才构建；否则几秒就结束，不产生新镜像 |

每次构建推两个标签：`latest`，以及构建当天的日期（如 `20261203`），用来回滚。

**公开还是私有仓库**：仓库里没有任何秘密（密码只在 VPS 的 `.env` 里），推荐公开。

| | 公开仓库 | 私有仓库 |
|---|---|---|
| Actions 用时 | 不限 | 占用每月免费额度（Free 计划 2000 分钟，一次构建只用其中一小部分） |
| arm64 runner | 4 核 | 2 核 |
| VPS 拉镜像 | 把 package 设成 Public 后免登录 | 要先 `docker login`（见第 4 步） |

package 的可见性和仓库是分开设置的：Packages → `cs50-selfhost` → Package settings → Change visibility。

公开仓库 60 天没有任何提交时，GitHub 会暂停定时任务，在 Actions 页面点一下就能重新启用。

**两个架构的分工**：amd64 是现在 VPS 用的架构，构建失败就不发布，VPS 继续用旧镜像；arm64 是为将来换 ARM VPS 准备的，它失败时照常发布 amd64（这次的 `latest` 里暂时没有 arm64），Actions 页面会有警告，第二天的定时检查会自动重试。将来换成 ARM VPS 的话，把 workflow 里两项的 `required` 对调；完全不需要 arm64，就把 workflow 里 `arm64` 那一项删掉。

### 2. 安装 Docker（Debian）

```bash
curl -fsSL https://get.docker.com | sh       # Docker 官方安装脚本，带 compose 插件
```

可选：给 Docker 设全局日志轮转，NPM 等其他容器也受益。写入 `/etc/docker/daemon.json` 后 `systemctl restart docker`，只对之后新建的容器生效：

```json
{ "log-driver": "json-file", "log-opts": { "max-size": "10m", "max-file": "3" } }
```

`compose.yaml` 里已经给 cs50 容器单独设了同样的轮转，不依赖这一步。

### 3. 共享网络和 NPM

```bash
docker network create dockernetwork
```

NPM 的 compose 文件里也加上同一个外部网络，这样 NPM 能直接用容器名 `cs50` 访问：

```yaml
networks:
  dockernetwork:
    external: true
```

NPM 的管理端口 81 不要直接暴露在公网上（Docker 映射的端口会绕过 ufw）。可以映射成 `127.0.0.1:81:81`，再用 `ssh -L 8181:127.0.0.1:81 你的VPS` 访问。

### 4. 启动 cs50 容器

VPS 上只需要 `compose.yaml` 和 `.env`，不需要 Dockerfile。可以直接 clone 仓库，也可以只复制这两个文件过去。

```bash
git clone https://github.com/l1ngth6/cs50-selfhost.git cs50 && cd cs50
cp .env.example .env
nano .env                          # 改 CS50_IMAGE、PASSWORD、CS50_DOMAIN
mkdir -p data/workspace data/home
docker compose pull                # 第一次要拉约 1.7 GB，耐心等
docker compose up -d
docker compose logs -f             # 看到 "HTTP server listening on http://0.0.0.0:8888/" 即成功
```

package 是私有的话，`pull` 之前先登录一次（凭据会保存在 VPS 上，以后不用再登）。密码处粘贴一个 classic personal access token，只勾选 `read:packages`：

```bash
docker login ghcr.io -u 你的GitHub用户名
```

### 5. Cloudflare

**DNS**：两条记录，都开**橙色云（Proxied）**，指向 VPS 的 IP：

| 类型 | 名称 | 用途 |
|---|---|---|
| A | `@` | 编辑器 |
| A | `*` | 所有端口预览 |

`*` 泛解析不包含根域名，所以两条都要。如果更想按需添加，也可以不建 `*`，用到哪个端口再加 `8080`、`5000` 这样的记录，其他配置都不用改。

**证书**：SSL/TLS → Origin Server → Create Certificate。默认就包含 `example.com` 和 `*.example.com`，有效期选 15 年，把证书和私钥分别存好（私钥只显示一次）。然后 SSL/TLS 加密模式选 **Full (strict)**。

### 6. Nginx Proxy Manager

1. SSL Certificates → Add → **Custom**，上传上一步的 Origin 证书和私钥。
2. Proxy Hosts → Add：
   - **Domain Names**：`example.com`、`*.example.com`
   - **Scheme** `http`，**Forward Hostname** `cs50`，**Forward Port** `8888`
   - **Websockets Support**：打开（必须，否则编辑器连不上）
   - **SSL**：选刚上传的证书，打开 Force SSL

### 7. 强烈建议：Cloudflare Access

容器里的 `ubuntu` 用户有免密 sudo，等于把一个 root shell 放到了公网，只靠一个密码不太稳。

Cloudflare Zero Trust（免费档 50 人以内）→ Access → Applications → Self-hosted。在同一个应用里加两个主机名：`example.com` 和 `*.example.com`（通配不包含根域名，所以要分别加）。策略只允许你自己的邮箱（一次性验证码）或 GitHub 登录。

## 第一次使用

打开 `https://example.com`，输入 `.env` 里的密码。

```bash
code hello.c        # 和 cs50.dev 一样
make hello
./hello
style50 hello.c
```

**check50 / submit50 要登录 GitHub**，推荐用 SSH 密钥（存在 `data/home` 里，重建容器也不会丢）：

```bash
ssh-keygen -t ed25519 -C "cs50-vps"
cat ~/.ssh/id_ed25519.pub        # 复制到 GitHub → Settings → SSH and GPG keys
ssh -T git@github.com            # 看到 "Hi 你的用户名" 即可
```

**预览网页**：运行 `http-server` 或 `flask run` 后，CS50 扩展会弹出 “Open in Browser”，或在 Ports 面板里点开，地址应是 `https://8080.example.com` 这类。万一打开的是 `127.0.0.1`，手动换成对应的子域名即可。端口上没有程序在跑时，打开会看到报错页面，这是正常的。

## 数据、升级与备份

数据都在 compose 文件旁边的 `data/` 里：

- `data/workspace`：作业代码
- `data/home`：SSH 密钥、编辑器设置、shell 历史

在宿主机上看到的属主是 uid 1000（容器里的 `ubuntu` 用户）。如果目录是 Docker 自动建的、属主是 root，启动脚本会自动改过来。

```bash
# 更新到 Actions 最新构建的镜像。会重建容器，打开的终端会断开，挑不用的时候做
docker compose pull && docker compose up -d
docker image prune -f              # 删掉被换下来的旧镜像

# 看当前跑的是哪个版本的底包和 code-server
docker inspect cs50 --format '{{json .Config.Labels}}'

# 备份（直接打包目录即可，也可以交给 restic / rsync）
tar czf cs50-backup-$(date +%F).tar.gz data/
```

**回滚**：在仓库的 Packages 页面找到之前的日期标签，把 `.env` 里的 `CS50_IMAGE` 改成例如 `ghcr.io/l1ngth6/cs50-selfhost:20261203`，再 `docker compose up -d`。回到最新版就改回 `latest`。

**Actions 用不了时**：在 VPS 上本地构建，构建慢一些但结果一样：

```bash
docker build --pull -t cs50-code-server:local .
# 然后把 .env 里改成 CS50_IMAGE=cs50-code-server:local，再 docker compose up -d
```

迁移到别的机器：把整个文件夹（含 `data/` 和 `.env`）复制过去，再 `docker compose up -d`（镜像会自动拉取）。

如果在界面里装了其他扩展：它们装在镜像内的目录，重建容器后会消失。长期要用的扩展，加到 `Dockerfile` 的列表里 push，等 Actions 构建完，再在 VPS 上 pull。

## 附：放在内网 PVE 虚拟机上

同一套文件可以直接用，只是证书换个来源：用真实域名 + Let's Encrypt DNS 验证申请通配证书，DNS 设为“仅 DNS（灰云）”指向内网 IP，或只写在内网 DNS 里。浏览器天然信任，不用导入自签 CA。不要用纯 HTTP：VS Code 网页版的 webview、剪贴板等功能要求 HTTPS（localhost 除外）。
