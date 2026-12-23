# envs — 个人常用中间件开发环境

MySQL / PostgreSQL / Oracle Free / Redis / RocketMQ / Gitea / GitLab CE / Nexus（Maven 私服），一个 `docker-compose.yml` 管完。
持久化数据默认落在 `./data/`（已 gitignore），配置和版本号集中在 `.env`。
**例外：MySQL、Redis、Oracle、GitLab、Nexus 走 named volume，不在 `./data`**——理由见「已知边界」。

## 快速开始

```bash
cp .env.example .env      # 改掉里面的密码
make up                   # 全部启动
make ps                   # 看状态，等到全部 healthy
make gitea-admin          # 建 Gitea 管理员（首次必需，见下文）
```

只起其中几个：`make up SVC=redis`，或直接 `docker compose up -d mysql redis`。

## 当前状态

2026-11-22 全部跑通：六个容器 `healthy`；MySQL 8.4.13 / PostgreSQL 18.7(aarch64) / Oracle 26ai Free / Redis 8.8 逐个真连查过；Gitea 管理员 `kangjia` 已建，SSH 走 2222 完成过一次真实 push + HTTP clone 验证（探针仓库和密钥已删）。
> 这批结论来自原来那台 Apple Silicon + OrbStack 的机器。本机已换成 Windows x64 + Docker Desktop，bind mount 的性能结论**不再成立**（见「已知边界」），`arm64` / OrbStack 相关的几条也待重测。

2026-12-08 在这台 Windows 上新增 GitLab CE 19.5.6 并验证通过：容器 `healthy`；`gitlab-ctl status` 十个服务（gitaly / gitlab-kas / gitlab-workhorse / logrotate / nginx / postgresql / puma / redis / sidekiq / sshd）全 `run`；`root` 密码用 `gitlab-rails runner` 的 `valid_password?` 服务端确认为 true；SSH 2224 探测返回 `Permission denied (publickey)`（未挂 key 时的预期结果，说明 git-shell 通）；`gitlab-backup create STRATEGY=copy` 跑通，空实例产物 820K。稳态内存 **2.56 GiB**，三个卷合计约 460 MB（data 458M / config 224K / logs 1.7M）。
> 这个数字是修完键名之后重测的：原先写 `puma['workers'] = 1` 是个不存在的键，Omnibus 不报错、直接忽略，实际起了 8 个 cluster worker，内存 **3.98 GiB**。正确键名 `puma['worker_processes']`，省了 1.4GB。核对方法：`make sh SVC=gitlab` 后 `ps -eo args | grep 'puma: cluster worker'`。

2026-12-09 补上 MySQL 和 Redis，顺带订正本机 daemon 事实：**Docker Desktop 已不在**，现在是 WSL Ubuntu 里的 docker-ce 29.10.1，data-root `/var/lib/docker` 在 ext4（`/` 盘 1007G / 剩 948G），VM 15.45 GiB 内存 / 8 核。下面「快速开始」和 GitLab 内存预算里提到 Docker Desktop 的句子按这套事实理解，措辞待统一。
> 验证过：两个容器 `healthy`，数据分别落在 named volume `envs_mysql-data` / `envs_redis-data`（全新库，`MYSQL_DATABASE=dev` 已自动建好）；从 **Windows 侧**（WSL mirrored 网络）`127.0.0.1:33060` 读到 MySQL 握手包（protocol 10 / server 8.4.13），`127.0.0.1:6379` 发 RESP `PING` 收到 `+PONG`，`SET`/`GET` 往返正常，AOF 在卷的 `/data/appendonlydir`。稳态内存 MySQL 426 MiB、Redis 6.3 MiB。
> `./data/mysql` 是 12-08 那套 Docker Desktop 留下的 datadir（~108MB），原样保留，`make reset SVC=mysql` 也不碰它；要里面的数据就临时挂回去 `mysqldump`。

2026-12-21 新增 Nexus Repository OSS 3.98.6（Maven 私服）并验证：容器 `healthy`，`GET /service/rest/v1/status` 200，数据落在 named volume `envs_nexus-data`（起步 3.9MB），`INSTALL4J_ADD_VM_PARAMS` 把堆压到 1g 后首启 RSS **909 MiB**（默认堆 2703m 会到 ~2GB）。
> 实测一个必须知道的点：**首启向导没过之前，仓库内容全部 401**——`/repository/maven-public/` 401，用 `/nexus-data/admin.password` 里的初始密码做 Basic Auth 访问 `/service/rest/v1/*` 同样 401，只有 `/` 首页 200。这一步只能在浏览器里做（没有可靠的 REST 旁路），见「Nexus（Maven 私服）」。
> 拉镜像这两天的真实情况：Clash 开了「允许局域网连接」+ dockerd 代理指向 `172.26.0.1:7897` 之后 WSL 才能出网；`docker.m.daocloud.io` 的 blob CDN 会 TLS 握手超时，已把 daemon 的 `registry-mirrors` 换成 `docker.1ms.run`。这个源的 blob 走 CloudFront，**必须继续走代理**——把它加进 `NO_PROXY` 变直连反而只有 ~50KB/s；走代理时节点好时能到 6.9MB/s，差时不到 1KB/s，510MB 的镜像实际拉了约 20 分钟。

2026-12-21 把 MySQL / Redis 也对局域网开放（`<LAN_IP>:33060` / `:6379`），先加固再放端口：Redis 加 `requirepass`（compose 命令行注入，健康检查同步改成带 `-a`，否则容器一直 `unhealthy`）、MySQL root 从 `123456` 轮换为强口令（进容器 `ALTER USER`，`.env` 同步）。实测从 LAN IP 拿到 MySQL 8.4.13 握手包 + `caching_sha2_password`，Redis `AUTH`→`+OK`、`PING`→`+PONG`；四个容器 healthy，VM 内存约 5.2GB / 15.4GB（Nexus 940MiB、GitLab 3.06GiB）。

> 顺手挖出一个一直存在的坑：`conf/mysql/dev.cnf` **从来没生效过**——容器日志里 `mysql: [Warning] World-writable config file '/etc/mysql/conf.d/dev.cnf' is ignored.`。根因是 9p/drvfs 把挂载文件一律给成 0777，mysqld 见到 world-writable 的配置直接跳过。生效值确实是默认值而非配置值：`innodb_buffer_pool_size=134217728`（128M，不是 256M）、`time_zone=SYSTEM`（不是 `+08:00`）；`character_set_server=utf8mb4` 看着像生效，其实那是 8.0+ 的默认值。要真生效得走 compose 的 `command:` 参数，或把配置文件放进 named volume / 镜像而不是 `/mnt/c`。

2026-11-23 换成非标准宿主端口（33060 / 54320 / 15210 / 63790 / 5888）、给 Redis 加上密码、关掉容器随 Docker 自启。四个库的凭据已用 `ALTER USER` 落库（数据保留，未 reset），新密码逐个真连验证过。

2026-12-15 加进 RocketMQ 5.5.0（`apache/rocketmq`，原生 arm64），namesrv + broker 两容器、broker 内嵌 gRPC proxy。跑通过一次真实收发（quickstart 生产者 + 消费者，`SEND_OK` 后消费者收到 `Hello RocketMQ xxx`），宿主四个端口逐个探活过。

2026-12-23 与远端合并（RocketMQ 那三个提交是在另一台机器上做的，和本地的 GitLab/Nexus 改动分叉）。冲突处置记在合并提交里；两边都保留之后有两个坑：`ROCKETMQ_PROXY_GRPC_PORT` 与 `NEXUS_PORT` 默认都是 8081（同机不能并起），以及远端的 redis/mysql 还挂在 `./data`、本机已迁 named volume——**另一台机器拉这个合并后直接 `make up` 会起成空库**，原数据没删，只是不再挂载，要先 `cp` 进卷。另外顺手订正：连接串表里 Postgres/gitea-db/Oracle 的宿主端口按 `.env` 改成 54320/54330/15210——此前写的 5432/5433/1521 是迁移前的旧值，而同文档上面「当前状态」2026-11-23 那条和下面的 Oracle 连接串一直是 54320/15210，表格自相矛盾。

## 服务与连接串

下文所有 `<LAN_IP>` 都是宿主的局域网地址，真实值只写在 `.env` 的 `LAN_IP`（仓库是公开的，内网地址不入库）；`scripts/wsl-lan-autostart.ps1` 建 portproxy 时也是从这里读。端口以各自机器的 `.env` 为准——下表是本机（Windows）的值，`.env.example` 里 Postgres/Oracle 的默认端口是 54320/15210。

| 服务 | 容器 | 地址 | 账号 |
|---|---|---|---|
| MySQL | `envs-mysql` | `127.0.0.1:33060`（LAN：`<LAN_IP>:33060`） | `root` / `$MYSQL_ROOT_PASSWORD`，业务库 `dev`；**数据在 named volume `envs_mysql-data`，不在 `./data`** |
| PostgreSQL | `envs-postgres` | `127.0.0.1:54320` | `postgres` / `$POSTGRES_PASSWORD`，库 `dev` |
| PostgreSQL（Gitea 专用） | `envs-gitea-db` | `127.0.0.1:54330` | `gitea` / `$GITEA_DB_PASSWORD` |
| Oracle 26ai Free | `envs-oracle` | `127.0.0.1:15210` | 见下；**数据在 named volume `envs_oracle-data`，不在 `./data`** |
| Redis | `envs-redis` | `127.0.0.1:6379`（LAN：`<LAN_IP>:6379`） | `requirepass` = `$REDIS_PASSWORD`（`make redis-cli` 已自带 `-a`）；**数据（AOF）在 named volume `envs_redis-data`，不在 `./data`** |
| RocketMQ NameServer | `envs-rocketmq-namesrv` | `127.0.0.1:9876` | 无认证 |
| RocketMQ Broker / Proxy | `envs-rocketmq-broker` | remoting `127.0.0.1:10911`（VIP `10909`）· gRPC `127.0.0.1:8081` | 无认证 |
| Gitea | `envs-gitea` | http://localhost:5888 | `$GITEA_ADMIN_USER` |
| GitLab CE | `envs-gitlab` | http://localhost:8929 | `root` / `$GITLAB_ROOT_PASSWORD`；SSH 走 2224；**数据在 named volume `envs_gitlab-{config,logs,data}`，不在 `./data`** |
| Nexus（Maven 私服） | `envs-nexus` | http://localhost:8081（LAN：`http://<LAN_IP>:8081`） | `admin` / 首启随机密码（`make nexus-password`）；**数据在 named volume `envs_nexus-data`，不在 `./data`** |

```
# Oracle：容器自带两个 PDB 概念，业务默认连 FREEPDB1
sys / $ORACLE_PASSWORD      @//localhost:15210/FREE   (as sysdba)
system / $ORACLE_PASSWORD   @//localhost:15210/FREEPDB1
```

```properties
# RocketMQ 4.x 协议 / rocketmq-spring-boot-starter（走 namesrv 发现 broker）
name-server=127.0.0.1:9876
# RocketMQ 5.x gRPC SDK（rocketmq-client-java，直连内嵌 proxy，不需要 namesrv）
endpoint=127.0.0.1:8081
```

宿主端口除 RocketMQ 外都是非标准的 3xxxx/5xxxx/6xxxx/15xxx，容器内端口不变（3306 / 5432 / 1521 / 6379），所以 `make mysql`、`make psql` 这类进容器的命令不用改。

**RocketMQ 是这套端口约定的唯一例外**：broker 上报给 namesrv 的地址是 `brokerIP1:listenPort`（见 `conf/rocketmq/broker.conf`），客户端拿到的就是这个地址、不经过 docker 的端口映射，所以宿主端口必须和容器内端口写成一样（9876 / 10911 / 10909 / 8081 全 1:1）。想改数值就得同时改 `listenPort` 和三个映射，VIP 通道还固定是 `listenPort-2`，收益不大。

Gitea 用的是**独立的 Postgres 容器**（`gitea-db`），和你自己项目用的 `postgres` 完全隔离：独立进程、独立数据目录 `data/gitea-db`、独立宿主端口 54330。升级或迁移 Gitea 时只需要 dump 这一个库。

### 局域网连 MySQL / Redis

2026-12-21 开放。三个条件缺一个就不通，照这个顺序排查：

1. `.env` 里 `MYSQL_BIND_IP=0.0.0.0`、`REDIS_BIND_IP=0.0.0.0`，然后 `docker compose up -d mysql redis` 重建（只 reload 不换绑定）。WSL 内 `ss -lntp | grep -E ':(33060|6379)'` 应看到 `0.0.0.0` + `docker-proxy`。
2. 宿主 portproxy：`<LAN_IP>:33060|6379 → <WSL 虚拟 IP>:同端口`。NAT 模式下 WSL 的 IP 每次重启可能变，所以靠 `scripts/wsl-lan-autostart.ps1` 登录时刷新。
3. Defender 入站规则 `envs MySQL 33060` / `envs Redis 6379`——也由同一个脚本补齐。

**从 Windows 本机用 `127.0.0.1` 测通了不能证明局域网通**：回环流量不过防火墙，portproxy 没建也能直连。验证要么换台设备，要么对本机的 LAN IP 发起握手：

```powershell
Test-NetConnection <LAN_IP> -Port 33060      # 看 TcpTestSucceeded
```

| 目标 | 地址 | 凭据 |
|---|---|---|
| MySQL | `<LAN_IP>:33060` | `root` / `$MYSQL_ROOT_PASSWORD`（2026-12-21 已从 `123456` 轮换，本机 IDE 和项目配置要跟着改） |
| Redis | `<LAN_IP>:6379` | 密码 `$REDIS_PASSWORD`（`make redis-cli` 已自带 `-a`） |

服务端 `skip_name_resolve=1`（镜像默认），主机名不参与账号匹配，从 `127.0.0.1` 连也命中 `root@%`——所以**没法给局域网单独配一个口令**，本机与局域网共用同一个 root。代价是这条子网上任何设备拿到 `.env` 里那个密码就能读写全部库；不想承担就只回退 `*_BIND_IP=127.0.0.1`，portproxy 留着不影响。

## Gitea 首次使用

`INSTALL_LOCK=true` + 关闭注册，所以网页上没有注册/安装入口，管理员只能用 CLI 建：

```bash
make gitea-admin
open http://localhost:5888     # 用 .env 里的 GITEA_ADMIN_USER / GITEA_ADMIN_PASSWORD 登录
```

然后在 设置 → SSH 密钥 里粘贴你的公钥（`~/.ssh/id_ed25519.pub`），并在 `~/.ssh/config` 加：

```
Host gitea-local
  HostName 127.0.0.1
  Port 2222
  User git
```

之后 remote 就能写成短形式：

```bash
git remote add origin git@gitea-local:kangjia/repo.git
ssh -T -p 2222 git@127.0.0.1     # 应返回 "Hi there, kangjia! You've successfully authenticated ..."
```

HTTP 方式走 `http://localhost:5888/kangjia/repo.git` + 账号密码。

## GitLab 首次使用

GitLab 是这批服务里最重的一个（稳态约 2.6GB），但和 Oracle 一样是 `restart: "no"`——Docker 启动时不会自己爬起来。注意 `make up` 不带 `SVC` 会**把它一起起**，只想起别的就显式指定：`make up SVC=redis`。

```bash
make up SVC=gitlab          # 首次 reconfigure + 建库 + migration，约 3~5 分钟
make ps                     # 等 envs-gitlab 变 healthy（start_period 300s，之前显示 starting 是正常的）
make gitlab-status          # 全 run 才算真的好；有 fail 就 make logs SVC=gitlab 看 reconfigure 报什么
```

`/-/readiness` 这个端点只对容器内和白名单 IP 开放：从 Windows 侧 `curl http://127.0.0.1:8929/-/readiness` 拿到的是 **404**，而容器内是 **200**。compose 里的 healthcheck 是 `CMD-SHELL` 在容器内执行的，所以健康状态是准的——别用宿主上的 404 判断 GitLab 坏了。要判断就访问 `http://localhost:8929/users/sign_in`（应 200）。

登录 `http://localhost:8929`，`root` / `$GITLAB_ROOT_PASSWORD`。密码是 compose 里 `gitlab_rails['initial_root_password']` 直接注入的，所以**不用**去捞 `/etc/gitlab/initial_root_password`（那个文件首次重启后 24 小时就被删）。注意这个值要过**两道 reconfigure 阶段的校验**，任一不过都是容器直接 `Exited (1)`、`gitlab-ctl` 都进不去：① 长度 ≥8；② 不能是"常见字符组合"——实测 `12345678` 被 seed 默认管理员时拒绝（`Password must not contain commonly used combinations of words and letters`）。所以 GitLab 是唯一不能用 `123456` 这类弱口令的服务。19.x 可能会在首次登录时要求改密码，改完记进 `.env`。

SSH 用 2224（2222 已被 Gitea 占了），`~/.ssh/config`：

```
Host gitlab-local
  HostName 127.0.0.1
  Port 2224
  User git
```

先把自己的公钥传到 GitLab（root → Preferences → SSH Keys），然后：

```bash
git remote add origin git@gitlab-local:root/repo.git
ssh -T -p 2224 git@127.0.0.1     # 传了 key 应返回 "Welcome to GitLab, @root!"
                                 # 没传 key 时是 "Permission denied (publickey)"，
                                 # 本机实测就是这个——它同样说明 2224 到 git-shell 的路是通的
```

docker daemon 已经配了 registry mirror（`docker info --format '{{json .RegistryConfig.Mirrors}}'` 能看到 `https://docker.1ms.run`；原先的 `docker.m.daocloud.io` 因为 blob CDN TLS 握手超时已换掉），所以本仓库这些 docker.io 上的镜像**直接按原名拉就行，不用 retag**——2026-12-09 拉 `mysql:8.4`（47 秒）和 `redis:8.8-alpine` 都是这么走的。只有 ghcr/quay 这类非 docker.io 的镜像源不受 mirror 覆盖，才需要显式写全名前缀。

## Nexus（Maven 私服）

单容器、内嵌存储、无外置 DB。自带三类仓库，客户端只需要记住 group 入口：

- `maven-public`（group）= `maven-central`（proxy，缓存外网）+ `maven-releases` / `maven-snapshots`（hosted，内部产物）
- 拉依赖、发正式包、发快照包都走同一个地址 `http://<host>:8081/repository/maven-public/`

```bash
make up SVC=nexus          # 首启约 30~60 秒变 healthy
make nexus-password        # 读首启 admin 随机密码（/nexus-data/admin.password，首次改密后文件被删）
```

**必须先过首启向导，否则私服完全不可用**：实测在向导完成前，`/repository/maven-public/` 返回 401，用初始密码做 Basic Auth 访问 `/service/rest/v1/*` 也返回 401（只有首页 `/` 是 200）。这一步没有可靠的 REST 旁路，只能在浏览器里做。

登录 `http://localhost:8081`（LAN：`http://<LAN_IP>:8081`）用 `admin` + `make nexus-password` 的密码，向导三步：改 admin 密码（改完记进笔记，`admin.password` 文件同时被删）→ **选 Allow anonymous access**（这样客户端拉依赖不用配账号）→ Docker realm 一步直接跳过。匿名只读开的是「拉依赖」；`deploy` 仍需账号，建议在 Nexus 里建一个带 `nx-deploy` 角色的专用用户，别用 admin。

Maven 客户端 `~/.m2/settings.xml`（所有外网仓都被 mirror 到私服）：

```xml
<settings>
  <mirrors>
    <mirror>
      <id>nexus</id>
      <mirrorOf>*</mirrorOf>
      <url>http://<LAN_IP>:8081/repository/maven-public/</url>
    </mirror>
  </mirrors>
  <!-- 发布内部包时用：id 与 pom 里的 distributionManagement 对应 -->
  <servers>
    <server><id>nexus-releases</id><username>deploy</username><password>...</password></server>
    <server><id>nexus-snapshots</id><username>deploy</username><password>...</password></server>
  </servers>
</settings>
```

项目 `pom.xml` 加 `distributionManagement`：

```xml
<distributionManagement>
  <repository>
    <id>nexus-releases</id>
    <url>http://<LAN_IP>:8081/repository/maven-releases/</url>
  </repository>
  <snapshotRepository>
    <id>nexus-snapshots</id>
    <url>http://<LAN_IP>:8081/repository/maven-snapshots/</url>
  </snapshotRepository>
</distributionManagement>
```

- 内网 http 地址对 Maven 3.8.1+ 的 http 拦截是例外：用户自定义 mirror 覆盖默认的 `maven-default-http-blocker`，上面这段直接可用；要跨公网访问再考虑反代 TLS。
- 缓存只会涨：Nexus 自带 cleanup policy / compact blobstore，长期跑要配。
- 数据全在 `envs_nexus-data`（缓存 + 内部产物 + 账号/配置），`make reset SVC=nexus` 会整卷清空重建。
- 局域网访问：`.env` 里 `NEXUS_BIND_IP=0.0.0.0`，宿主侧还要 8081 的 portproxy + Defender 规则，这两条由 `scripts/wsl-lan-autostart.ps1` 统一补（`$lanPorts` / `$fwNames` 已含 8081），用管理员 PowerShell 跑一次脚本即可。实测跑完 `http://<LAN_IP>:8081/` 直接 200。排查顺序：WSL 内 `ss -tlnp` 确认监听在 `0.0.0.0` → 宿主 `localhost:8081` 通**不能**证明 LAN 通（回环不过防火墙）→ 查 portproxy → 查防火墙规则。

## 配置改在哪里

- **`.env`**：镜像版本、宿主端口、密码。改端口 `make up` 重建容器即可；**改密码只改这里不生效**，已初始化的库要进容器 `ALTER USER`（或 `make reset` 清空重来，会删数据）。
- **`conf/`**：`mysql/dev.cnf`、`redis/redis.conf`、`rocketmq/broker.conf`。**注意 `dev.cnf` 实际是被 mysqld 忽略的**（9p 挂载 → world-writable），别改它指望生效。Redis 的密码**不写在 `redis.conf` 里**（那文件入库），由 compose 用 `--requirepass` 从 `.env` 传进去。
- **RocketMQ**：`conf/rocketmq/broker.conf` 改完 `make restart SVC=rocketmq-broker` 生效（集群名、`brokerIP1`、`listenPort` 都在这里）。JVM 堆不在配置文件里，是 compose 的 `HEAP_OPTS` 环境变量（镜像原生支持，不覆盖就是 namesrv 1g + broker 2g）。
- **Gitea**：compose 里的 `GITEA__section__KEY` 会在**每次启动时**写进 `data/gitea-config/app.ini` 对应项，所以改 env 生效、不用进容器编辑文件；反过来，直接在容器里改 `app.ini` 会被下次启动的 env 覆盖掉。
- **GitLab**：compose 里 `GITLAB_OMNIBUS_CONFIG` 那一段是**在每次 reconfigure 时被 `eval` 的 Ruby**（镜像 `/assets/gitlab.rb:35`），它**不会写进** `/etc/gitlab/gitlab.rb`——去那个文件里 grep 是找不到的。反过来，`/etc/gitlab/gitlab.rb` 在 named volume 里，容器重建/reconfigure 都不会重写它（实测 recreate 之后 mtime 停在首启那一刻），所以 `make sh SVC=gitlab` 手改是**留得住**的；而且它是在 env 之后加载的（`/assets/gitlab.rb:37` 的 `from_file`），同名键取消注释就是**文件赢**。基线改动还是写回 compose，别只留在容器里。生效方式分两种：改了 **compose/`.env`** 里的 `GITLAB_OMNIBUS_CONFIG` 必须 `docker compose up -d gitlab`（重建才换 environment，`make gitlab-reconfigure` 重读的是旧 env，等于白跑）；只改了**卷里的 `gitlab.rb`** 才用 `make gitlab-reconfigure`。
- **Nexus**：没有挂 `conf/`，仓库/账号/清理策略全在 Web UI 里改，存在 `envs_nexus-data` 卷里，不进仓库。唯一的环境变量是 compose 里的 JVM 参数（`INSTALL4J_ADD_VM_PARAMS`，默认堆 2703m 已压到 1g），改了要 `docker compose up -d nexus` 重建。

## 常用命令

```bash
make logs SVC=gitea       # 跟某个服务日志
make sh SVC=oracle        # 进容器 shell
make mysql / psql / gitea-psql / redis-cli / sqlplus
make mqadmin ARGS="clusterList"                    # RocketMQ 管理工具（地址走容器里的 NAMESRV_ADDR）
make mqadmin ARGS="topicList"
make mqadmin ARGS="updatetopic -t MyTopic -c DefaultCluster -w 4 -r 4"   # 显式建主题（broker 已开自动建主题，不建也能发）
make nexus-password       # Nexus 首启 admin 随机密码
make gitlab-status        # GitLab 内部服务是否全 run（比 docker ps 准）
make gitlab-psql          # GitLab 自带 PG；gitlab-console / gitlab-reconfigure 同理
make gitlab-backup        # gitlab-backup create，产物从 named volume 拷进 backup/
make reset SVC=mysql      # 清空该服务数据重建（先打印将删除的内容并要求确认）
                          # SVC=mysql|redis|oracle|gitlab|nexus 删的是 named volume
                          #   envs_mysql-data / envs_redis-data / envs_oracle-data / envs_gitlab-{config,logs,data} / envs_nexus-data
                          # 其余服务删 data/<SVC> 目录
make backup               # pg_dump gitea 库 + 打包仓库/LFS 目录到 backup/
```

## 已知边界

- 端口默认只绑 `127.0.0.1`。要让局域网其他设备访问，把 `.env` 里对应的 `*_BIND_IP` 改成 `0.0.0.0`，再补 portproxy + Defender 规则（见「局域网连 MySQL / Redis」和「Nexus」）。目前 MySQL / Redis / GitLab / Nexus 已对局域网开放；**Redis 已加 `requirepass`、MySQL 已换强口令**，`123456` 这种强度扛不住同网段嗅探，没这两条不要放 0.0.0.0。
- `conf/` 是通过 9p 挂进容器的，权限一律 0777，所以 **mysqld 会整份忽略 `conf/mysql/dev.cnf`**（world-writable 安全策略），Redis 不受影响是因为它的 `bind`/`appendonly` 确实在读。别把 MySQL 的参数期望放在那个文件里，见「当前状态」2026-12-21。
- 实测资源（Apple Silicon + OrbStack 时期的数字，本机待重测）：六个容器常驻内存约 2.7GB（Oracle 2.0GB、MySQL 0.45GB，其余各几十 MB）。磁盘开销约 11.7GB——镜像 8GB（Oracle 镜像解包 6.1GB）+ Oracle 卷 3.3GB + `./data` 0.34GB。RocketMQ 那边另算：`HEAP_OPTS` 压到总堆 ~768M 后 broker 0.78GB + namesrv 0.22GB，镜像约 0.6GB。
- **Nexus 和 RocketMQ proxy 抢同一个宿主端口 8081**（`NEXUS_PORT` / `ROCKETMQ_PROXY_GRPC_PORT` 默认值相同）。两个服务同机同起时后起的那个会报 `address already in use`；RocketMQ 的宿主端口受 `brokerIP1:listenPort` 约束不便改，要同跑建议换 Nexus 的。
- **RocketMQ 的 `brokerIP1` 写死 `127.0.0.1`，只服务宿主机上的应用**：客户端是从 namesrv 拿这个地址直连 broker 的，所以跑在 `envnet` 里的容器化消费者会连到自己容器的回环。真需要容器互连，把 `brokerIP1` 换成 `rocketmq-broker`（容器内客户端也就不能再用宿主 10911 那套端口了）。局域网访问同理要改成宿主实际 IP。
- RocketMQ 无认证（开源版默认不开 ACL），且 `autoCreateTopicEnable=true` 方便开发——生产不是这么配的，别把这套直接搬上去。
- proxy 只映射了 gRPC 的 `8081`，`8080`（proxy 的 HTTP/remoting 入口）没映射：宿主要么直连 remoting `10911`，要么走 gRPC。HA 端口 `10912` 单机用不上，也没映射。
- Oracle：`.env` 里 tag 是 `23-slim-faststart`（跟内部版本号 23.26.x），产品实际是 **Oracle AI Database 26ai Free**；已验证镜像 `arch=arm64`，Apple Silicon 原生运行不走 Rosetta。许可仅限开发/测试，不能用于生产。要 11g/12c 那种老版本行为只能换 `platform: linux/amd64` 模拟。
- `apache/rocketmq:5.5.0` 同样已验证 `arch=arm64` 原生。
- `mysql:5.7` 官方没有 arm64 镜像；真有 5.7 需求只能 amd64 模拟，或换 MariaDB。
- 剩下的 `./data`（postgres / gitea-db / gitea）还在 bind mount 上，比 named volume 慢，换来的是能直接看、能一键删、备份就是打包目录。**慢多少取决于宿主**：Mac/OrbStack 上是 virtiofs（可接受），本机 `/mnt/c` 实测是 **9p**（`/proc/mounts` 里 `drvfs;path=C:\`）——同 daemon 内 `dd bs=4k count=2000 conv=fsync`：**bind mount 9.4 MB/s vs named volume 537 MB/s，差 57 倍**。MySQL 已于 2026-12-09 迁进 named volume，要不要把这三个也迁过去还没拍板。
- **MySQL / Redis / Oracle / GitLab / Nexus 五个走 named volume，原因分两类**：
  - **性能**：MySQL（InnoDB 刷盘）、GitLab（Gitaly + 内置 PG 全是 fsync 密集，9p 上 `git push` 会卡到秒级，官方也反对给 Gitaly 用 NFS 类文件系统）、Redis（AOF `appendfsync` 默认 everysec，收益小，主要是让 fsync 密集型服务口径一致）、Nexus（仓库全是小文件读写，9p 上拉依赖会明显变慢）。查看：`docker volume ls | grep -E 'mysql|redis|gitlab|nexus'`。
  - **功能**：Oracle——镜像 `/opt/oracle/oradata/FREE/` 自带约 1.8GB 种子数据文件，bind mount 的空目录会把它们整个盖掉 → `ORA-00205` 控制文件找不到、容器反复重启；named volume 首次挂载空卷时 Docker 会把镜像内容复制进卷。查看：`docker volume inspect envs_oracle-data`。
- **宿主端口必须留在 49152 以下**。WSL 是 mirrored 网络，VM 和 Windows 共用一个端口空间，而 Windows 的 TCP 动态端口区是 49152–65535（`netsh int ipv4 show dynamicport tcp`）——落在里面的宿主端口会被任意出站连接抢先占走，`docker compose up` 报 `failed to bind host port 127.0.0.1:63790/tcp: address already in use`，且能不能起来看运气。`.env` 原先的 `REDIS_PORT=63790` 就是这么翻车的，已改回 6379。33060/54320/54330/15210 都在安全区。
- 本机当前**直连 `registry-1.docker.io` 不通**（TLS 握手失败，`docker compose pull` 返回 Bad Gateway，需挂代理）。实测可达的替代源：`docker.m.daocloud.io`、`docker.gitea.com`、`container-registry.oracle.com`、`ghcr.io`。
- Gitea 数据库 schema 升级**不可回滚**。要 `make pull` 升 Gitea 大版本，先 `make backup`。
- GitLab 数据库 schema 同样**不可回滚**，而且跨 minor 只能逐级升（19.5 → 19.6 → …，不能跳），跨大版本要先升到位数的最新 patch。升前必做 `make gitlab-backup`。`.env` 里版本 pin 到 patch 就是这个原因。
- GitLab 的内存预算：这台机器 Docker Desktop 的 daemon 跑在 WSL2 VM 里，`free -m` 和 `docker info` 都报 **15824 MB**（宿主 32GB 的默认 50%，`settings-store.json` 里没有 Memory/Cpus 键，即 Docker Desktop 没另设上限）。GitLab 官方单节点基线是 8 vCPU / 16 GB、下限 8 GB，所以 compose 里砍成了 `puma['worker_processes']=1` + `sidekiq['concurrency']=5` + 关掉内置 Prometheus，并给容器加了 `mem_limit: 6g`。**实测稳态只占 2.56 GiB**（`docker stats` 读数，键名修对之后；修之前 8 个 puma worker 是 3.98 GiB），和 Oracle(约 2GB) + MySQL(0.43GB) + Gitea/gitea-db(0.14GB) 全开也才约 5.2GB / 15.8GB，同时跑没压力——我之前猜的"GitLab 和 Oracle 不要同时开"是错的。真要顶到上限，入口是 Docker Desktop → Settings → Resources 调高内存（它改的就是 WSL 那一层的配额），而不是在容器内部调参数。
- GitLab 官方**不支持 Docker for Windows**（文档原话），主要痛点是挂载卷权限和性能——named volume 已经规避掉绝大部分，但这条路仍属非官方支持：只当本地开发环境用，别放不可重建的数据。首次登录建议 `make gitlab-status` 全 run 再动配置。
