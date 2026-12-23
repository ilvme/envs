.DEFAULT_GOAL := help
DC := docker compose
-include .env

.PHONY: help up down stop restart pull ps logs sh mysql psql gitea-psql redis-cli sqlplus gitea-admin mqadmin nexus-password gitlab-status gitlab-reconfigure gitlab-psql gitlab-console gitlab-backup reset backup

help: ## 列出可用命令
	@grep -hE '^[a-zA-Z_-]+:.*?##' $(MAKEFILE_LIST) | awk -F':.*?## ' '{printf "  %-18s %s\n", $$1, $$2}'
	@echo ''
	@echo '  变量: SVC=<服务名>  可选 mysql|postgres|gitea-db|oracle|redis|gitea|gitlab|nexus|rocketmq-namesrv|rocketmq-broker'
	@echo '        ARGS=<参数>   仅 mqadmin 用，如 make mqadmin ARGS="clusterList"'

up: ## 启动全部服务，或 make up SVC=gitea 只起一个（含依赖）
	$(DC) up -d $(SVC)

down: ## 停止并删除容器，保留 data/ 下所有数据
	$(DC) down

stop: ## 只停止容器，不删除
	$(DC) stop

restart: ## 重启服务，或 make restart SVC=gitea
	$(DC) restart $(SVC)

pull: ## 拉取 .env 里指定版本的新镜像
	$(DC) pull

ps: ## 查看容器状态与健康检查
	$(DC) ps

logs: ## 跟日志，make logs SVC=gitea
	$(DC) logs -f --tail=100 $(SVC)

sh: ## 进容器 shell，make sh SVC=gitea
	$(DC) exec $(SVC) sh -l

mysql: ## MySQL root 命令行
	$(DC) exec mysql mysql -uroot -p'$(MYSQL_ROOT_PASSWORD)'

psql: ## 开发库 Postgres 命令行
	$(DC) exec postgres psql -U postgres

gitea-psql: ## Gitea 专用库命令行
	$(DC) exec gitea-db psql -U '$(GITEA_DB_USER)' -d '$(GITEA_DB_NAME)'

redis-cli: ## Redis 命令行（自动带 requirepass）
	$(DC) exec redis redis-cli --no-auth-warning -a '$(REDIS_PASSWORD)'

sqlplus: ## Oracle sqlplus（system 账号，连 FREEPDB1）
	$(DC) exec oracle sqlplus -s 'system/$(ORACLE_PASSWORD)@//localhost:1521/FREEPDB1'

gitea-admin: ## 创建 Gitea 管理员账号（幂等，已存在则报错跳过）
	$(DC) exec gitea gitea admin user create \
		--username '$(GITEA_ADMIN_USER)' \
		--password '$(GITEA_ADMIN_PASSWORD)' \
		--email '$(GITEA_ADMIN_EMAIL)' \
		--admin --must-change-password=false || echo '账号可能已存在，跳过'

mqadmin: ## RocketMQ 管理工具，make mqadmin ARGS="clusterList"
	@# 地址来自容器里的 NAMESRV_ADDR，-n 只能跟在子命令后面，所以这里不传
	$(DC) exec rocketmq-broker sh mqadmin $(ARGS)

nexus-password: ## 打印 Nexus 首启 admin 随机密码（首次登录改密后该文件会被删）
	@$(DC) exec nexus cat /nexus-data/admin.password 2>/dev/null || echo 'admin.password 不存在（多半已经初始化改过密码）'; echo

# ---------- GitLab ----------
# GitLab 是 Omnibus 单容器，PG/Redis/nginx 都在容器内，所以这些命令全部要 exec 进去。

gitlab-status: ## GitLab 内部服务状态（比 docker ps 准，reconfigure 失败在这能看出来）
	$(DC) exec gitlab gitlab-ctl status

gitlab-reconfigure: ## 手改卷里的 /etc/gitlab/gitlab.rb 后触发；改 compose 的 GITLAB_OMNIBUS_CONFIG 得 up -d 重建，这里重读的是旧 env
	$(DC) exec gitlab gitlab-ctl reconfigure

gitlab-psql: ## GitLab 自带 PG 命令行（库名固定 gitlabhq_production）
	$(DC) exec gitlab /opt/gitlab/bin/gitlab-psql -d gitlabhq_production

gitlab-console: ## gitlab-rails console，改应用层配置比直接动 DB 安全
	$(DC) exec gitlab gitlab-rails console

# gitlab-backup 明确不含 gitlab-secrets.json（执行时会提示），丢了它备份 tar 无法恢复；
# 而它在 named volume envs_gitlab-config 里，make reset / docker volume rm 一下就没了，
# 所以这里连 secrets 和 gitlab.rb 一起拷出到 backup/。
gitlab-backup: ## GitLab 官方备份 + 密钥备份，产物拷进 backup/
	@mkdir -p backup
	@ts=$$(date +%Y%m%d-%H%M%S); \
	$(DC) exec -T gitlab gitlab-backup create STRATEGY=copy; \
	f=$$($(DC) exec -T gitlab sh -c 'ls -t /var/opt/gitlab/backups/*.tar | head -1'); \
	$(DC) cp gitlab:"$$f" backup/gitlab-$$ts.tar; \
	$(DC) cp gitlab:/etc/gitlab/gitlab-secrets.json backup/gitlab-secrets-$$ts.json; \
	$(DC) cp gitlab:/etc/gitlab/gitlab.rb backup/gitlab.rb-$$ts; \
	ls -lh backup/gitlab-$$ts.tar backup/gitlab-secrets-$$ts.json

reset: ## 清空某服务的数据并重建，make reset SVC=mysql
	@test -n '$(SVC)' || { echo '用法: make reset SVC=mysql'; exit 1; }
	# mysql/redis 的数据在 named volume 里，data/mysql 是 12-08 那套 Docker Desktop 留下的
	# 旧 datadir，reset 不会碰它（要清就手动 rm）。
	@case '$(SVC)' in \
		gitea) dirs='data/gitea data/gitea-config';; \
		mysql|redis|oracle|gitlab|nexus) dirs='';; \
		*) dirs='data/$(SVC)';; \
	esac; \
	for p in $$dirs; do [ -d "$$p" ] || { echo "未找到数据目录: $$p"; exit 1; }; done; \
	case '$(SVC)' in \
		mysql) echo '  envs_mysql-data (named volume)';; \
		redis) echo '  envs_redis-data (named volume)';; \
		oracle) echo '  envs_oracle-data (named volume)';; \
		gitlab) echo '  envs_gitlab-config / envs_gitlab-logs / envs_gitlab-data (named volume)';; \
		nexus) echo '  envs_nexus-data (named volume：仓库缓存 + 内部产物 + 配置全在里面)';; \
		*) echo '将删除以下目录:'; du -sh $$dirs;; \
	esac; \
	printf '确认删除? [y/N] '; read ans; [ "$$ans" = 'y' ] || { echo '已取消'; exit 1; }; \
	$(DC) stop $(SVC) >/dev/null; \
	if [ -n "$$dirs" ]; then rm -rf $$dirs; fi; \
	case '$(SVC)' in \
		mysql) docker volume rm envs_mysql-data >/dev/null 2>&1 || true;; \
		redis) docker volume rm envs_redis-data >/dev/null 2>&1 || true;; \
		oracle) docker volume rm envs_oracle-data >/dev/null 2>&1 || true;; \
		gitlab) docker volume rm envs_gitlab-config envs_gitlab-logs envs_gitlab-data >/dev/null 2>&1 || true;; \
		nexus) docker volume rm envs_nexus-data >/dev/null 2>&1 || true;; \
	esac; \
	$(DC) up -d $(SVC)

backup: ## 备份 Gitea（数据库 dump + 仓库/LFS 目录）
	@mkdir -p backup
	@ts=$$(date +%Y%m%d-%H%M%S); \
	$(DC) exec -T gitea-db pg_dump -U '$(GITEA_DB_USER)' '$(GITEA_DB_NAME)' | gzip > backup/gitea-db-$$ts.sql.gz; \
	tar czf backup/gitea-$$ts.tar.gz data/gitea data/gitea-config; \
	ls -lh backup/gitea-$$ts.tar.gz backup/gitea-db-$$ts.sql.gz
