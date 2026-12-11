<h3 align="center">DSH Mobile Server</h3>

<!-- 2026-12-03 移除入群入口与相关说明。 -->
<p align="center">
  <img src="assets/banner.jpg" alt="AI-HUB：手机和平板上的 DeepSeek Harness 会话界面" width="760">
</p>

<p align="center">
  <img alt="license" src="https://img.shields.io/badge/license-MIT-blue?style=flat-square">
  <img alt="Rust" src="https://img.shields.io/badge/Rust-000000?style=flat-square&logo=rust&logoColor=white">
</p>

<p align="center">让手机连回你家里那台电脑。</p>

**中转服务器。** 手机和电脑之间隔着公网，这里是它们的落脚点：转发 HTTP、SSE 与 WebSocket，桌面插件从内网主动建一条出站 WSS 隧道上来。用户的电脑因此不需要公网 IP，也不用在路由器上开端口。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/WNLUO/dsh-mobile-server/main/assets/connection-dark.svg">
    <img src="https://raw.githubusercontent.com/WNLUO/dsh-mobile-server/main/assets/connection-light.svg" alt="手机 App 经中转或局域网连到你电脑上的 DeepSeek Harness" width="720">
  </picture>
</p>

图上中间那台就是你部署的这个服务。默认它就只把连接对上、把帧转过去：模型怎么选、文件放哪、会话记录存哪儿，都在用户自己那台电脑上。不配环境变量、不开控制台时行为就这一种；打开可选的历史 blob 存储也只是额外存一份密文（不持钥、不解密），见下面的环境变量。

## 功能

### 转发

- HTTP、SSE、WebSocket 三条都转，帧级透传 —— 手机上的进度条就是电脑那边的进度。
- 隧道由电脑这边主动出站建立，双向流量都走这一条连接，内网机器因此能被公网够到。
- 移动端列表用的镜像快照在隧道抖动时兜一下，不至于一断就空白。

### 可选能力

- **中转控制台**：微信登录、激活码、准入模式、主控端与被控端 —— 和转发在同一个二进制里，不用另起一套服务。
- **iOS 离线推送**：由总控负责，中转不配置也不处理。
- **紧急完整包**：插件的 OTA 物料也放在这里下发。

### 运维

- `/healthz` 健康检查，前面挂反代就能接监控。
- 日志轮转模板在部署目录里，路径按你的机器改。

## 部署

### Docker Compose（一键启动）

装了 Docker（含 Compose 插件）的机器，**不用克隆整个仓库**——只需下面三个文件（从本仓库根目录拷到部署目录）：`docker-compose.yml`、`Caddyfile`、`.env.example`。然后：

```sh
cp .env.example .env      # 可选：改端口/域名/密钥；不建 .env 也能按默认值直接起
docker compose up -d
```

就这两条命令，不用预装 Rust、Node，也不用编译 —— relay 镜像直接从 Docker Hub 拉预构建好的（amd64/arm64 都有），Caddy 镜像 Docker 自动拉。启动后：

```sh
curl http://localhost/healthz      # 返回 ok 即正常
docker compose logs -f relay       # 看 relay 日志
docker compose ps                  # 看两个容器状态
```

**这套编排加了什么文件**（都在仓库根目录）：

| 文件 | 作用 |
| --- | --- |
| `docker-compose.yml` | 编排 `relay` + `caddy` 两个服务和四个命名卷；默认拉 Docker Hub 预构建镜像（`.env` 里 `RELAY_IMAGE` 可切 GHCR），把 `.env` 变量透传给 relay，把宿主机端口映射到 Caddy |
| `Caddyfile` | 反代到 relay，关掉响应缓冲（`flush_interval -1`），保证 SSE 流式与 WebSocket 隧道不被攒批 |
| `.env.example` | 所有可调项及其默认值的样例；复制成 `.env` 后按需修改 |
| `Dockerfile` / `.dockerignore` | 只在「自己从源码构建」时才需要，跟随仓库保存；三阶段构建（rust 编 relay → node 编控制台 → slim 运行），`.dockerignore` 排除 `.git`/`node_modules`/`target` |

**默认行为**：纯转发模式（`PLATFORM_ENABLED=0`，控制台不开）。Caddy 监听宿主机 `80`（HTTPS 端口 `443` 也映射了，但默认配置是纯 HTTP，不用证书），反代到容器内 relay 的 `18788`。容器内固定注入 `HOST=0.0.0.0`、`PORT=18788`、`PLATFORM_WEB_ROOT`、`PLATFORM_DB_PATH`、`SELF_UPDATE=0`（自更新关掉，避免运行中替换二进制）。

**隧道注册密钥**：首次启动自动生成 64 位随机密钥写到命名卷的 `/opt/dsh-relay/data/tunnel-register-secret`（权限 0600），日志会打印提示；重启沿用同一份。取出来填到宿主插件的「注册密钥」（或环境变量 `DSH_RELAY_REGISTER_SECRET`）：

```sh
docker compose exec relay cat /opt/dsh-relay/data/tunnel-register-secret
```

数据在命名卷里，`docker compose down` 再 `up` 不会丢（想彻底重置用 `docker compose down -v`）。

**开控制台 / 上 HTTPS**：编辑 `.env`，把 `PLATFORM_ENABLED=1` 并填 OIDC 三项（缺 `PLATFORM_OIDC_CLIENT_SECRET` 时 relay 自检会报控制台不可用，但转发不受影响）；配真实域名时把 `Caddyfile` 首行的 `:80` 改成你的域名以启用 Caddy 自动申请证书，同时把 `.env` 里 `PLATFORM_PUBLIC_BASE_URL` 改成 `https://你的域名`（cookie 的 Secure 标志和 OIDC 回调地址都基于它）。

**升级**：`docker compose pull && docker compose up -d` 拉最新镜像重建容器；要改代码自己编，则放开 `docker-compose.yml` 里的 `build` 段并在部署目录放齐源码，再 `docker compose up -d --build`。自更新（`SELF_UPDATE`）在容器里是关的。

**镜像放哪**：relay 镜像默认推在 **Docker Hub** —— `879667723/dsh-mobile-server:latest`，同时推 GHCR —— `ghcr.io/mlxa0324/dsh-mobile-server:latest`。`.github/workflows/docker-image.yml` 在推 `main` 或打 `docker-v*` 标签时构建 amd64 + arm64 双架构并推两处。每台机器 `docker compose up -d` 直接拉，**没有一台需要编译**。切换仓库只改 `.env` 里的 `RELAY_IMAGE`（Docker Hub 免登录；GHCR 本 fork 公开也免登录）。

**给 fork 配 Docker Hub 推送**：Docker Hub 免费账号就能存公开镜像。在 hub.docker.com 注册后：
1. **hub.docker.com → Account Settings → Security → New Access Token**，名称随意、权限选 `Read, write, delete`，生成后复制保存（只显示一次）。
2. 在你的 fork 仓库 **Settings → Secrets and variables → Actions**：
   - **Variables → New repository variable**：`DOCKERHUB_USERNAME` = 你的 Docker Hub 用户名
   - **Secrets → New repository secret**：`DOCKERHUB_TOKEN` = 上一步的 Access Token（不是登录密码）
3. 之后推 `main` / 打 tag / 手动触发都会自动推到 `<用户名>/dsh-mobile-server`。两项没配时 workflow 只推 GHCR，不影响原流程。镜像仓库默认在 Docker Hub 是**公开**的（免登录拉），要私有需去 Hub 上改仓库可见性并在部署机 `docker login`。

### 原生安装（systemd）

在一台 Linux 服务器上，`root` 跑一次：

```sh
curl -fsSLO https://raw.githubusercontent.com/WNLUO/dsh-mobile-server/main/server/relay/rust/deploy/install-binary.sh
sudo sh install-binary.sh
```

它下载**已经编好的静态包**（x86_64 / aarch64 都发），先核对 sha256、再真跑一次确认这个包在这台机器上起得来，然后装成 systemd 服务并打开自动更新。不用装 Rust，不用编译。

包是静态链接的 musl 二进制，Rocky / Debian / Ubuntu / Alpine 共用同一份，不用挑发行版、也不用装运行时依赖。

服务默认监听 `127.0.0.1:18788`，前面配 HTTPS/WSS 反向代理（Caddy 或 Nginx 都行，证书 Let's Encrypt 一类自动签发）。

新版本发布后，装了的中转会自己升：下载 → 核对 → 试跑 → 替换 → 重启 → 自检，起不来自动回滚到上一版。要改代码、自己编一份改造版，走仓库里的 `deploy/install.sh`（源码路线，会装 Rust 并编译）。

## 环境变量

默认部署（纯转发）一个环境变量都不用配。下表按用途分组，列出**全部**可配置项；布尔项的值接受 `1` / `true` / `yes`（大小写不敏感），其余为假。带「Docker 固定」字样的项在 Compose 里已写死，一般不改。事实源是 `server/relay/rust/src/config.rs`（转发）与 `server/relay/rust/src/console/config.rs`（控制台）。

### Compose 编排层（写在 `.env`，由 `docker-compose.yml` 消费）

| 变量 | 默认值 | 用途 |
| --- | --- | --- |
| `RELAY_IMAGE` | `879667723/dsh-mobile-server:latest` | relay 镜像来源。默认 Docker Hub；切 GHCR 设 `ghcr.io/mlxa0324/dsh-mobile-server:latest`。 |
| `PUBLIC_HTTP_PORT` | `80` | 宿主机 HTTP 端口，映射到 Caddy 容器。本机 80 被占用时改这里。 |
| `PUBLIC_HTTPS_PORT` | `443` | 宿主机 HTTPS 端口映射。默认纯 HTTP 用不上，配域名启用自动 HTTPS 时需要。 |
| `RELAY_DOMAIN` | `relay.example.com` | 传给 Caddy 容器的域名提示；实际是否启用 HTTPS 取决于 `Caddyfile` 首行是否改成域名。 |
| `PLATFORM_PUBLIC_BASE_URL` | `http://127.0.0.1` | relay 对外地址。OIDC 回调地址由它拼出，控制台 cookie 的 Secure 标志也由它决定（`https` 开头才置 Secure）。域名 HTTPS 部署必须改成 `https://你的域名`。 |

### 转发核心（`config.rs`；一般不动，仅大流量/特殊网络才调）

| 变量 | 默认值 | 用途 |
| --- | --- | --- |
| `HOST` | `127.0.0.1` | 监听地址。**Docker 固定 `0.0.0.0`**（容器内必须监听所有网卡才能被 Caddy 访问）。明文监听非回环地址时日志会提示要放在可信 TLS 反代之后。 |
| `PORT` | `8700` | 监听端口。**Docker 固定 `18788`**。 |
| `TRUSTED_PROXY_CIDRS` | 回环地址 | 可信反向代理 CIDR 列表（逗号分隔），决定 `X-Forwarded-For` 一类头是否采信。默认只信回环，正好匹配 "Caddy 与 relay 同容器网络" 的部署。 |
| `MAX_FRAME_BYTES` | `8MB`（上限 64MB） | 单帧字节上限，超了整条隧道断开。 |
| `MAX_BODY_BYTES` | `67MB`（上限 256MB） | 单请求体字节上限，比各路由上限宽一截。 |
| `MAX_PENDING` | `256`（上限 100000） | 最多同时等待响应的请求数。 |
| `MAX_SSE_CONNECTIONS` | `64`（上限 10000） | 每条隧道最多同时开多少条 SSE（按宿主电脑计）。 |
| `MAX_SSE_PER_DEVICE` | `3`（上限 64） | 同一台手机最多占几条 SSE，超了顶掉自己最早那条。 |
| `MAX_WS_CONNECTIONS` | `256`（上限 10000） | WebSocket 连接总数上限。 |
| `MAX_WS_MESSAGE_BYTES` | `8MB`（上限 64MB） | 单条 WS 消息字节上限。 |
| `MAX_WS_QUEUE_BYTES` | `16MB`（上限 128MB） | 每连接待发队列字节上限。 |
| `WS_HEARTBEAT_MS` | `15000`（上限 600000） | WS 心跳间隔（毫秒）。 |
| `WS_PONG_TIMEOUT_MS` | `60000`（上限 600000） | WS 心跳超时（毫秒）。 |
| `TUNNEL_HEARTBEAT_MS` | `15000`（上限 600000） | 隧道心跳间隔（毫秒）。 |
| `TUNNEL_PONG_TIMEOUT_MS` | `60000`（上限 600000） | 隧道心跳超时（毫秒）；刻意大于宿主侧，让宿主先发现断线重连。 |
| `UNREGISTERED_TIMEOUT_MS` | `5000`（上限 60000） | 隧道连上后多久必须自报实例号，超时断开（清理空连接）。 |
| `UPSTREAM_HEADER_TIMEOUT_MS` | `30000`（上限 600000） | 等上游响应头的超时（毫秒）。 |

以上整数项越界或非整数会**直接报错退出**，没有静默修正。

### 隧道注册密钥与安全

| 变量 | 默认值 | 用途 |
| --- | --- | --- |
| `TUNNEL_REGISTER_SECRET` | 空 = 不校验 | 隧道注册密钥。设置后，宿主插件注册帧里的 `secret` 必须逐字节一致，否则拒绝该隧道。防止别人知道实例号后顶掉你的隧道、截走手机请求（含凭据头）。**公用中转务必开启**；宿主插件侧对应 `registerSecret` / `DSH_RELAY_REGISTER_SECRET`。 |
| `TUNNEL_SECRET_AUTOGEN` | `0`（关） | 首次启动且未设 `TUNNEL_REGISTER_SECRET` 时，自动生成 64 位随机密钥写到数据目录的 `tunnel-register-secret`（0600），重启沿用。**Docker Compose 默认开**（`=1`）。 |
| `MIN_PLUGIN_VERSION` | 空 = 不拦 | 最低可接受插件版本（形如 `0.4.7`）。低于它的宿主在注册阶段被挡下，手机收到带 `plugin_too_old` 的 503，而不是「电脑不在线」。 |

### 镜像缓存与历史 blob

| 变量 | 默认值 | 用途 |
| --- | --- | --- |
| `MIRROR_CACHE` | `1`（开） | 宿主离线时用最后一份镜像兜底（会话清单与工作区，标 stale）。关掉后连正文都不落盘，只留每台的凭据摘要——不想让中转持有会话内容就设 `0`。 |
| `MIRROR_FALLBACK_MS` | `2500`（上限 60000） | 宿主多久没回来就先用缓存（毫秒）。弱网下先给缓存再取消上游。`0` = 只关弱网计时兜底，上游 5xx 时仍可用镜像。 |
| `BLOB_STORE` | `0`（关） | 历史 blob 存储。开启后只存密文——中转不持钥、不解密，取密文按设备凭据摘要放行。 |
| `MAX_BLOB_BYTES` | `5MB`（上限 64MB） | 单条 blob 上限，超了拒收并保留旧的。与 `MAX_FRAME_BYTES` 硬耦合：base64 后超帧会断开整条隧道，配置不合法时启动直接报错。 |
| `MAX_BLOB_PER_INSTANCE_BYTES` | `64MB`（上限 1GB） | 每实例的 blob 总量上限。 |
| `MAX_BLOB_TOTAL_BYTES` | `512MB`（上限 8GB） | 全局 blob 总量上限，超了按更新时间从旧到新淘汰。 |
| `BLOB_TTL_SECONDS` | `604800`（7 天，上限 1 年） | blob 存活时长（秒），读写时顺手清过期。 |
| `DEBUG_SSE` | `0`（关） | 打开 SSE 调试日志。 |
| `DEBUG_SYNC_STATS` | `0`（关） | 每分钟按实例打一行「收到多少 sync 帧、多大」，用于排查谁还在推整份镜像。 |

### 自更新

| 变量 | 默认值 | 用途 |
| --- | --- | --- |
| `SELF_UPDATE` | `0`（关） | 开启后中转自己检查并升到更新源上的新版本。**Docker 固定 `0`**——容器中靠重建镜像升级，不让运行中替换二进制。 |
| `SELF_UPDATE_INTERVAL_SECONDS` | `86400`（1 天） | 查新间隔（秒），只允许 1 天～1 周，越界报错。 |
| `SELF_UPDATE_SOURCE` | 编译期内置（源码编译为空） | 更新源基址，逗号分隔按顺序尝试，每个下面要能取到 `latest.json`。**只接受 `https://`**（本机回环 `127.0.0.1` / `localhost` 调试可例外），明文 http 源会被拒绝并跳过。 |

### 控制台（微信登录 / 激活码 / 准入；`PLATFORM_ENABLED=1` 才生效）

| 变量 | 默认值 | 用途 |
| --- | --- | --- |
| `PLATFORM_ENABLED` | `0`（关） | 控制台总开关。关闭时中转只做转发；下面这些项都只在开启时生效。 |
| `PLATFORM_OIDC_ISSUER` | 空 | OIDC 发行方 URL，微信登录对接用。 |
| `PLATFORM_OIDC_CLIENT_ID` | `dsh-hub-platform` | OIDC 客户端 ID。 |
| `PLATFORM_OIDC_CLIENT_SECRET` | 空 | OIDC 客户端密钥。**开启控制台时必填**，否则 relay 自检报「控制台不可用」（转发不受影响）。 |
| `PLATFORM_OIDC_REDIRECT_URI` | `{PUBLIC_BASE_URL}/api/platform/v1/auth/callback` | OIDC 回调地址，一般不用改。 |
| `PLATFORM_OIDC_SCOPE` | `openid profile wechat_identity` | OIDC 请求 scope。 |
| `PLATFORM_OIDC_STATE_TTL_SECONDS` | `600` | 登录态 state 的有效期（秒）。 |
| `PLATFORM_OIDC_TIMEOUT_MS` | `10000` | 请求 OIDC 的超时（毫秒）。 |
| `PLATFORM_ADMIN_SUBS` | 空 | 管理员 OIDC sub 白名单，逗号分隔，命中即管理员。 |
| `PLATFORM_BOOTSTRAP_FIRST_ADMIN` | `0`（关） | 开启后「库里还没有用户时第一个登录的人自动成为管理员」。自建首次部署要么开它，要么先把自己的 sub 放进 `PLATFORM_ADMIN_SUBS`，否则登录进去也没有管理权。 |
| `PLATFORM_SESSION_COOKIE` | `dsh_platform_session` | 会话 cookie 名。 |
| `PLATFORM_SESSION_TTL_SECONDS` | `2592000`（30 天） | 会话有效期（秒）。 |
| `PLATFORM_WEB_PREFIX` | `/platform` | 控制台页面路由前缀。 |
| `PLATFORM_DB_PATH` | `data/console.db` | 控制台 SQLite 库路径。**Docker 固定 `/opt/dsh-relay/data/console.db`**。 |
| `PLATFORM_WEB_ROOT` | 空 | 控制台静态资源目录。**Docker 固定 `/opt/dsh-relay/dist-console`**。 |
| `PLATFORM_OTA_ROOT` | `data/plugin-ota` | OTA 包存放目录。 |
| `PLATFORM_OTA_CONTROL_TOKEN` | 空 = 发布接口关闭 | OTA 发布令牌，发布时用 `Authorization: Bearer <token>` 带上；下载不受影响。 |
| `PLATFORM_MASTER_URL` | 空 | 外部主控地址（公网必须 `https://`）；留空则把本机当主控（自托管模式）。 |
| `PLATFORM_CLAIM_CODE` | 空 | 向主控认领节点用的认领码。 |
| `PLATFORM_MASTER_TOKEN` | 空 | 主控访问令牌。 |
| `PLATFORM_NODE_NAME` | 主机名 | 本机作为被控端时显示的名字。 |
| `PLATFORM_ACCEPTS_REPORTS` | `1`（开） | 是否接收被控端上报。 |
| `PLATFORM_REPORT_INTERVAL_SECONDS` | `300` | 向主控上报的间隔（秒），自动钳在 30～86400。 |
| `PLATFORM_RATE_LIMIT_WINDOW_SECONDS` | `60` | 限流窗口（秒），钳在 1～3600。 |
| `PLATFORM_LICENSE_RATE_LIMIT` | `30` | 激活码接口每窗口请求上限，钳在 1～100000。 |
| `PLATFORM_REPORT_RATE_LIMIT` | `60` | 上报接口每窗口请求上限，钳在 1～100000。 |

**iOS 离线推送由总控负责，中转没有相关配置。**

### 客户端侧（插件，非本服务）

| 变量 | 用途 |
| --- | --- |
| `DSH_RELAY_REGISTER_SECRET` | 桌面插件无头部署时提供注册密钥，等同设置里的「注册密钥」，须与服务端 `TUNNEL_REGISTER_SECRET` 或自动生成的文件内容一致。 |

## 开发与测试

需要 Rust 工具链和 Node.js：

```sh
npm ci
npm ci --prefix server/relay/rust/console
npm run test:relay-core
npm run test:relay
npm run build:relay
npm run test:e2e
```

- `server/relay/`：Rust 中转服务与可选管理控制台。
- `server/relay-core/`：中转与插件共用的协议类型表、Rust 编解码实现及协议说明。

帧类型表以 `server/relay-core/protocol-types.js` 为准。插件内的协议副本需与它保持一致；Rust 对撞测试使用仓库内的 JS 测试实现作为字节级参照。

## 为什么做这个

DeepSeek Harness 跑在家里的电脑上，人出门在外，手机要连回来。麻烦在两头都够不着对方：绝大多数家庭宽带没有公网地址，路由上开端口既不现实也不安全，而手机在外面也没有别的办法找到你那台机器。

所以需要一台有公网地址的机器当落脚点，手机和电脑各自连上它，由它把两边对上。这个中转就是那个落脚点，它做的事刻意压得很窄 —— 对上连接、转发帧，剩下的都留在用户自己那台电脑上。

## 和别的方案比

**现成的内网穿透（frp、ngrok 一类）**：网络能打通，但你要自己维护一套配置，而且它们不认识 App 和插件之间的协议 —— 配对、二维码、设备凭据这些还得另想办法。

**直连 VPN（Tailscale、WireGuard）**：网络层能通，代价是手机上常开 VPN，而且只在你自己的设备之间有效，别人装上 App 也连不到你这台。

**直接把端口暴露到公网**：要公网 IP、要 DDNS、要自己扛 TLS，家用宽带大多拿不到固定地址，安全面也全靠自己盯。

## 配套的客户端

桌面插件与手机 App 都在 <https://github.com/WNLUO/dsh-mobile-plugin>，App 的下载入口和配对步骤见那边的 README。

## 交流与反馈

有问题发邮件到 <admin@wnluo.com> 或 <wnluo2@gmail.com>。用着顺手就给仓库点个 star。

## License

MIT，见 [LICENSE](LICENSE)。
