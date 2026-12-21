.DEFAULT_GOAL := help
DC := docker compose
-include .env

.PHONY: help up down stop restart pull ps logs sh mysql psql gitea-psql redis-cli sqlplus gitea-admin mqadmin reset backup

help: ## 列出可用命令
	@grep -hE '^[a-zA-Z_-]+:.*?##' $(MAKEFILE_LIST) | awk -F':.*?## ' '{printf "  %-14s %s\n", $$1, $$2}'
	@echo ''
	@echo '  变量: SVC=<服务名>  可选 mysql|postgres|gitea-db|oracle|redis|gitea|rocketmq-namesrv|rocketmq-broker'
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

redis-cli: ## Redis 命令行（自动带密码）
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

reset: ## 清空某服务的数据并重建，make reset SVC=mysql
	@test -n '$(SVC)' || { echo '用法: make reset SVC=mysql'; exit 1; }
	@case '$(SVC)' in \
		gitea) dirs='data/gitea data/gitea-config';; \
		oracle) dirs='';; \
		*) dirs='data/$(SVC)';; \
	esac; \
	for p in $$dirs; do [ -d "$$p" ] || { echo "未找到数据目录: $$p"; exit 1; }; done; \
	if [ '$(SVC)' = 'oracle' ]; then echo '  envs_oracle-data (named volume)'; else echo '将删除以下目录:'; du -sh $$dirs; fi; \
	printf '确认删除? [y/N] '; read ans; [ "$$ans" = 'y' ] || { echo '已取消'; exit 1; }; \
	$(DC) stop $(SVC) >/dev/null; \
	if [ -n "$$dirs" ]; then rm -rf $$dirs; fi; \
	if [ '$(SVC)' = 'oracle' ]; then docker volume rm envs_oracle-data >/dev/null 2>&1 || true; fi; \
	$(DC) up -d $(SVC)

backup: ## 备份 Gitea（数据库 dump + 仓库/LFS 目录）
	@mkdir -p backup
	@ts=$$(date +%Y%m%d-%H%M%S); \
	$(DC) exec -T gitea-db pg_dump -U '$(GITEA_DB_USER)' '$(GITEA_DB_NAME)' | gzip > backup/gitea-db-$$ts.sql.gz; \
	tar czf backup/gitea-$$ts.tar.gz data/gitea data/gitea-config; \
	ls -lh backup/gitea-$$ts.tar.gz backup/gitea-db-$$ts.sql.gz
