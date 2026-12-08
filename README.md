# envs — 个人常用中间件开发环境

MySQL / PostgreSQL / Oracle Free / Redis / Gitea / GitLab CE，一个 `docker-compose.yml` 管完。
所有持久化数据落在 `./data/`（已 gitignore，**Oracle 和 GitLab 除外**，见下文），配置和版本号集中在 `.env`。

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

## 服务与连接串

| 服务 | 容器 | 地址 | 账号 |
|---|---|---|---|
| MySQL | `envs-mysql` | `127.0.0.1:3306` | `root` / `$MYSQL_ROOT_PASSWORD`，业务库 `dev` |
| PostgreSQL | `envs-postgres` | `127.0.0.1:5432` | `postgres` / `$POSTGRES_PASSWORD`，库 `dev` |
| PostgreSQL（Gitea 专用） | `envs-gitea-db` | `127.0.0.1:5433` | `gitea` / `$GITEA_DB_PASSWORD` |
| Oracle 26ai Free | `envs-oracle` | `127.0.0.1:1521` | 见下；**数据在 named volume `envs_oracle-data`，不在 `./data`** |
| Redis | `envs-redis` | `127.0.0.1:6379` | 无密码 |
| Gitea | `envs-gitea` | http://localhost:5888 | `$GITEA_ADMIN_USER` |
| GitLab CE | `envs-gitlab` | http://localhost:8929 | `root` / `$GITLAB_ROOT_PASSWORD`；SSH 走 2224；**数据在 named volume `envs_gitlab-{config,logs,data}`，不在 `./data`** |

```
# Oracle：容器自带两个 PDB 概念，业务默认连 FREEPDB1
sys / $ORACLE_PASSWORD      @//localhost:1521/FREE   (as sysdba)
system / $ORACLE_PASSWORD   @//localhost:1521/FREEPDB1
```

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

镜像不是从 docker.io 直接拉的（本机直连不通，见「已知边界」），升级或换版本时先走镜像源再 retag：

```bash
docker pull docker.m.daocloud.io/gitlab/gitlab-ce:<新版本>-ce.0
docker tag  docker.m.daocloud.io/gitlab/gitlab-ce:<新版本>-ce.0 gitlab/gitlab-ce:<新版本>-ce.0
```

## 配置改在哪里

- **`.env`**：镜像版本、宿主端口、密码。改完 `make down && make up`。
- **`conf/`**：`mysql/dev.cnf`、`redis/redis.conf`。
- **Gitea**：compose 里的 `GITEA__section__KEY` 会在**每次启动时**写进 `data/gitea-config/app.ini` 对应项，所以改 env 生效、不用进容器编辑文件；反过来，直接在容器里改 `app.ini` 会被下次启动的 env 覆盖掉。
- **GitLab**：compose 里 `GITLAB_OMNIBUS_CONFIG` 那一段是**在每次 reconfigure 时被 `eval` 的 Ruby**（镜像 `/assets/gitlab.rb:35`），它**不会写进** `/etc/gitlab/gitlab.rb`——去那个文件里 grep 是找不到的。反过来，`/etc/gitlab/gitlab.rb` 在 named volume 里，容器重建/reconfigure 都不会重写它（实测 recreate 之后 mtime 停在首启那一刻），所以 `make sh SVC=gitlab` 手改是**留得住**的；而且它是在 env 之后加载的（`/assets/gitlab.rb:37` 的 `from_file`），同名键取消注释就是**文件赢**。基线改动还是写回 compose，别只留在容器里。生效方式分两种：改了 **compose/`.env`** 里的 `GITLAB_OMNIBUS_CONFIG` 必须 `docker compose up -d gitlab`（重建才换 environment，`make gitlab-reconfigure` 重读的是旧 env，等于白跑）；只改了**卷里的 `gitlab.rb`** 才用 `make gitlab-reconfigure`。

## 常用命令

```bash
make logs SVC=gitea       # 跟某个服务日志
make sh SVC=oracle        # 进容器 shell
make mysql / psql / gitea-psql / redis-cli / sqlplus
make gitlab-status        # GitLab 内部服务是否全 run（比 docker ps 准）
make gitlab-psql          # GitLab 自带 PG；gitlab-console / gitlab-reconfigure 同理
make gitlab-backup        # gitlab-backup create，产物从 named volume 拷进 backup/
make reset SVC=mysql      # 清空该服务数据重建（先打印将删除的内容并要求确认）
                          # SVC=oracle 删的是 named volume envs_oracle-data，不是目录
                          # SVC=gitlab 删的是 envs_gitlab-{config,logs,data} 三个卷
make backup               # pg_dump gitea 库 + 打包仓库/LFS 目录到 backup/
```

## 已知边界

- 端口默认只绑 `127.0.0.1`。要让局域网其他设备访问，把 `.env` 里对应的 `*_BIND_IP` 改成 `0.0.0.0`——Redis 无密码，改之前先想清楚。
- 实测资源：六个容器常驻内存约 2.7GB（Oracle 2.0GB、MySQL 0.45GB，其余各几十 MB），OrbStack 分配 8GB 有余量。磁盘开销约 11.7GB——镜像 8GB（Oracle 镜像解包 6.1GB）+ Oracle 卷 3.3GB + `./data` 0.34GB。
- Oracle：`.env` 里 tag 是 `23-slim-faststart`（跟内部版本号 23.26.x），产品实际是 **Oracle AI Database 26ai Free**；已验证镜像 `arch=arm64`，Apple Silicon 原生运行不走 Rosetta。许可仅限开发/测试，不能用于生产。要 11g/12c 那种老版本行为只能换 `platform: linux/amd64` 模拟。
- `mysql:5.7` 官方没有 arm64 镜像；真有 5.7 需求只能 amd64 模拟，或换 MariaDB。
- 数据在 bind mount 上，比 named volume 慢，换来的是能直接看、能一键删、备份就是打包目录。**但慢多少取决于宿主**：Mac/OrbStack 上是 virtiofs（可接受），这台 Windows 的 Docker Desktop 上实测是 **9p**——`/proc/mounts` 显示 `drvfs;path=C:\`，同 daemon 内 `dd bs=4k count=2000 conv=fsync`：**bind mount 9.4 MB/s vs named volume 537 MB/s，差 57 倍**。MySQL / 两个 Postgres / Gitea 现在都吃这个税，后续考虑把 `./data/*` 换成 named volume。
- **Oracle 和 GitLab 是仅有的两个 named volume 例外，原因不同**：
  - Oracle 是**功能问题**——镜像 `/opt/oracle/oradata/FREE/` 自带约 1.8GB 种子数据文件，bind mount 会把它们整个盖掉 → `ORA-00205` 控制文件找不到、容器反复重启；named volume 首次挂载时 Docker 会把镜像内容复制进卷。查看：`docker volume inspect envs_oracle-data`。
  - GitLab 是**性能问题**——Gitaly 和内置 PG 全是 fsync 密集型（WAL 刷盘、pack 写入、`git gc`），在 9p 上会慢到不可用；GitLab 官方也明确反对给 Gitaly 用 NFS 类文件系统，而 9p 本质就是网络 FS。查看：`docker volume ls | grep gitlab`。
- 本机当前**直连 `registry-1.docker.io` 不通**（TLS 握手失败，`docker compose pull` 返回 Bad Gateway，需挂代理）。实测可达的替代源：`docker.m.daocloud.io`、`docker.gitea.com`、`container-registry.oracle.com`、`ghcr.io`。
- Gitea 数据库 schema 升级**不可回滚**。要 `make pull` 升 Gitea 大版本，先 `make backup`。
- GitLab 数据库 schema 同样**不可回滚**，而且跨 minor 只能逐级升（19.5 → 19.6 → …，不能跳），跨大版本要先升到位数的最新 patch。升前必做 `make gitlab-backup`。`.env` 里版本 pin 到 patch 就是这个原因。
- GitLab 的内存预算：这台机器 Docker Desktop 的 daemon 跑在 WSL2 VM 里，`free -m` 和 `docker info` 都报 **15824 MB**（宿主 32GB 的默认 50%，`settings-store.json` 里没有 Memory/Cpus 键，即 Docker Desktop 没另设上限）。GitLab 官方单节点基线是 8 vCPU / 16 GB、下限 8 GB，所以 compose 里砍成了 `puma['worker_processes']=1` + `sidekiq['concurrency']=5` + 关掉内置 Prometheus，并给容器加了 `mem_limit: 6g`。**实测稳态只占 2.56 GiB**（`docker stats` 读数，键名修对之后；修之前 8 个 puma worker 是 3.98 GiB），和 Oracle(约 2GB) + MySQL(0.43GB) + Gitea/gitea-db(0.14GB) 全开也才约 5.2GB / 15.8GB，同时跑没压力——我之前猜的"GitLab 和 Oracle 不要同时开"是错的。真要顶到上限，入口是 Docker Desktop → Settings → Resources 调高内存（它改的就是 WSL 那一层的配额），而不是在容器内部调参数。
- GitLab 官方**不支持 Docker for Windows**（文档原话），主要痛点是挂载卷权限和性能——named volume 已经规避掉绝大部分，但这条路仍属非官方支持：只当本地开发环境用，别放不可重建的数据。首次登录建议 `make gitlab-status` 全 run 再动配置。
