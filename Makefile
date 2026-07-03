.PHONY: help up down clean smoke run

help:
	@echo "make up              - 啟動 influxdb + grafana"
	@echo "make down            - 停止並保留資料"
	@echo "make clean           - 停止並清除 volume"
	@echo "make smoke           - 執行 examples/smoke-test.js 驗證整套 pipeline"
	@echo "make run SCRIPT=...  - 執行指定腳本並輸出到 InfluxDB（例如 SCRIPT=scripts/my-test.js）"

up:
	docker compose up -d influxdb grafana

down:
	docker compose down

clean:
	docker compose down -v

smoke:
	$(MAKE) run SCRIPT=examples/smoke-test.js

run:
	@if [ -z "$(SCRIPT)" ]; then \
		echo "用法: make run SCRIPT=path/to/script.js（相對於本 repo 根目錄，例如 scripts/my-test.js）"; \
		exit 1; \
	fi
	docker compose run --rm k6 run /$(SCRIPT)
