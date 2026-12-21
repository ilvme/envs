# envs — 个人常用中间件开发环境

MySQL / PostgreSQL / Oracle Free / Redis / RocketMQ / Gitea，一个 `docker-compose.yml` 管完。
所有持久化数据落在 `./data/`（已 gitignore，Oracle 除外，见下文），配置和版本号集中在 `.env`。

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

2026-11-23 换成非标准宿主端口（33060 / 54320 / 15210 / 63790 / 5888）、给 Redis 加上密码、关掉容器随 Docker 自启。四个库的凭据已用 `ALTER USER` 落库（数据保留，未 reset），新密码逐个真连验证过。

2026-12-15 加进 RocketMQ 5.5.0（`apache/rocketmq`，原生 arm64），namesrv + broker 两容器、broker 内嵌 gRPC proxy。跑通过一次真实收发（quickstart 生产者 + 消费者，`SEND_OK` 后消费者收到 `Hello RocketMQ xxx`），宿主四个端口逐个探活过。

## 服务与连接串

| 服务 | 容器 | 地址 | 账号 |
|---|---|---|---|
| MySQL | `envs-mysql` | `127.0.0.1:33060` | `root` / `$MYSQL_ROOT_PASSWORD`，业务库 `dev` |
| PostgreSQL | `envs-postgres` | `127.0.0.1:54320` | `postgres` / `$POSTGRES_PASSWORD`，库 `dev` |
| PostgreSQL（Gitea 专用） | `envs-gitea-db` | `127.0.0.1:5433` | `gitea` / `$GITEA_DB_PASSWORD` |
| Oracle 26ai Free | `envs-oracle` | `127.0.0.1:15210` | 见下；**数据在 named volume `envs_oracle-data`，不在 `./data`** |
| Redis | `envs-redis` | `127.0.0.1:63790` | `default` 用户 / `$REDIS_PASSWORD`（只填密码，不填用户名） |
| RocketMQ NameServer | `envs-rocketmq-namesrv` | `127.0.0.1:9876` | 无认证 |
| RocketMQ Broker / Proxy | `envs-rocketmq-broker` | remoting `127.0.0.1:10911`（VIP `10909`）· gRPC `127.0.0.1:8081` | 无认证 |
| Gitea | `envs-gitea` | http://localhost:5888 | `$GITEA_ADMIN_USER` |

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

Gitea 用的是**独立的 Postgres 容器**（`gitea-db`），和你自己项目用的 `postgres` 完全隔离：独立进程、独立数据目录 `data/gitea-db`、独立宿主端口 5433。升级或迁移 Gitea 时只需要 dump 这一个库。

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

## 配置改在哪里

- **`.env`**：镜像版本、宿主端口、密码。改端口 `make up` 重建容器即可；**改密码只改这里不生效**，已初始化的库要进容器 `ALTER USER`（或 `make reset` 清空重来，会删数据）。
- **`conf/`**：`mysql/dev.cnf`、`redis/redis.conf`、`rocketmq/broker.conf`。Redis 的密码**不写在 `redis.conf` 里**（那文件入库），由 compose 用 `--requirepass` 从 `.env` 传进去。
- **RocketMQ**：`conf/rocketmq/broker.conf` 改完 `make restart SVC=rocketmq-broker` 生效（集群名、`brokerIP1`、`listenPort` 都在这里）。JVM 堆不在配置文件里，是 compose 的 `HEAP_OPTS` 环境变量（镜像原生支持，不覆盖就是 namesrv 1g + broker 2g）。
- **Gitea**：compose 里的 `GITEA__section__KEY` 会在**每次启动时**写进 `data/gitea-config/app.ini` 对应项，所以改 env 生效、不用进容器编辑文件；反过来，直接在容器里改 `app.ini` 会被下次启动的 env 覆盖掉。

## 常用命令

```bash
make logs SVC=gitea       # 跟某个服务日志
make sh SVC=oracle        # 进容器 shell
make mysql / psql / gitea-psql / redis-cli / sqlplus
make mqadmin ARGS="clusterList"                    # RocketMQ 管理工具（地址走容器里的 NAMESRV_ADDR）
make mqadmin ARGS="topicList"
make mqadmin ARGS="updatetopic -t MyTopic -c DefaultCluster -w 4 -r 4"   # 显式建主题（broker 已开自动建主题，不建也能发）
make reset SVC=mysql      # 清空该服务数据重建（先打印将删除的内容并要求确认）
                          # SVC=oracle 删的是 named volume envs_oracle-data，不是目录
make backup               # pg_dump gitea 库 + 打包仓库/LFS 目录到 backup/
```

## 已知边界

- 端口默认只绑 `127.0.0.1`。要让局域网其他设备访问，把 `.env` 里对应的 `*_BIND_IP` 改成 `0.0.0.0`——现在 Redis 也有密码了，但 `123456` 这种强度扛不住公网，只适合本机回环。
- 实测资源：八个容器全起常驻内存约 3.7GB（Oracle 2.0GB、RocketMQ broker 0.78GB + namesrv 0.22GB、MySQL 0.45GB，其余各几十 MB），OrbStack 分配 8GB 有余量。磁盘：镜像约 8.6GB（Oracle 解包 6.1GB + RocketMQ 0.6GB）+ Oracle 卷 3.3GB + `./data` 约 0.4GB。
- **RocketMQ 的 `brokerIP1` 写死 `127.0.0.1`，只服务宿主机上的应用**：客户端是从 namesrv 拿这个地址直连 broker 的，所以跑在 `envnet` 里的容器化消费者会连到自己容器的回环。真需要容器互连，把 `brokerIP1` 换成 `rocketmq-broker`（容器内客户端也就不能再用宿主 10911 那套端口了）。局域网访问同理要改成宿主实际 IP。
- RocketMQ 无认证（开源版默认不开 ACL），且 `autoCreateTopicEnable=true` 方便开发——生产不是这么配的，别把这套直接搬上去。
- proxy 只映射了 gRPC 的 `8081`，`8080`（proxy 的 HTTP/remoting 入口）没映射：宿主要么直连 remoting `10911`，要么走 gRPC。HA 端口 `10912` 单机用不上，也没映射。
- Oracle：`.env` 里 tag 是 `23-slim-faststart`（跟内部版本号 23.26.x），产品实际是 **Oracle AI Database 26ai Free**；已验证镜像 `arch=arm64`，Apple Silicon 原生运行不走 Rosetta。许可仅限开发/测试，不能用于生产。要 11g/12c 那种老版本行为只能换 `platform: linux/amd64` 模拟。
- `apache/rocketmq:5.5.0` 同样已验证 `arch=arm64` 原生。
- `mysql:5.7` 官方没有 arm64 镜像；真有 5.7 需求只能 amd64 模拟，或换 MariaDB。
- 数据在 bind mount（virtiofs）上，比 named volume 慢一些，换来的是能直接看、能一键删、备份就是打包目录。
- **Oracle 是唯一的例外，必须用 named volume**：镜像 `/opt/oracle/oradata/FREE/` 自带约 1.8GB 种子数据文件，bind mount 会把它们整个盖掉 → `ORA-00205` 控制文件找不到、容器反复重启；named volume 首次挂载时 Docker 会把镜像内容复制进卷，实测正常。查看位置：`docker volume inspect envs_oracle-data`。
- 本机当前**直连 `registry-1.docker.io` 不通**（TLS 握手失败，`docker compose pull` 返回 Bad Gateway，需挂代理）。实测可达的替代源：`docker.m.daocloud.io`、`docker.gitea.com`、`container-registry.oracle.com`、`ghcr.io`。
- Gitea 数据库 schema 升级**不可回滚**。要 `make pull` 升 Gitea 大版本，先 `make backup`。
