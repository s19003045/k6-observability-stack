# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 目前狀態

已依照 `docs/k6-observability-stack-SPEC.md` 完成初版實作並實機驗證通過（`make up` → `make smoke` → Grafana 看得到資料、`make down`/`make up`/`make clean` 行為、外部 app 接入流程都已用真實 Docker 容器測試過）。規格書仍是本專案的權威來源，之後若要調整架構或新增功能，先確認是否牴觸規格中的技術決策與非目標。`docs/ARCHITECTURE.md` 已補齊，涵蓋下面各節提到的相容性細節。

## 專案定位

可重用、與被測系統解耦的壓力測試觀測性基礎設施：獨立的 Docker Compose 堆疊，包含 k6（壓測引擎）、InfluxDB v1.8（時序資料庫）、Grafana（視覺化）。其他 app repo 透過 named external Docker network（`k6-observability-net`）接入使用，兩邊各自獨立 `docker compose up`。

**這個 repo 不做的事**：
- 不包含任何特定 project 的壓測腳本 — 那些屬於被測 app 的版本控制範圍，`./scripts/` 只是掛載點
- 不包含被測試的目標應用程式本身
- 不負責 CI/CD pipeline 邏輯
- 不做 cAdvisor/node-exporter 容器資源監控、Prometheus remote write、多環境設定切換、Grafana 多使用者權限管理（未來擴充方向記錄在 ARCHITECTURE.md）

## 關鍵技術決策（不可自行更改，理由見規格 §9）

- **InfluxDB 選 v1.8，不是 v2 或 Prometheus**：k6 官方/社群 dashboard 對 v1 schema 相容性最成熟。已進入維護模式，之後遷移需同步整份替換 dashboard。
- **k6 容器不內建任何測試腳本**：測試腳本是被測 app 的 API 契約，只能透過 volume 掛載進 `/scripts`。
- **所有 image 版本釘選明確版號**，禁止 `latest`。目前釘選：`influxdb:1.8.10`、`grafana/grafana:13.1.0`、`grafana/k6:1.8.0`（2026-07 查證，見下方版本更新注意事項）。

## 架構重點

- **k6 服務是 on-demand，不是常駐服務**：`docker-compose.yml` 裡 `k6` 服務標記 `profiles: ["tools"]`，所以 `docker compose up`（`make up`）只會啟動 `influxdb` + `grafana`。`make smoke` / `make run` 底層都是 `docker compose run --rm k6 run <script>`，Compose 允許明確指定的服務忽略 profile 限制。
- **腳本路徑掛載規則**：`./scripts` → 容器 `/scripts`，`./examples` → 容器 `/examples`。`make run SCRIPT=scripts/foo.js` 在容器內執行 `/scripts/foo.js`；`make smoke` 是 `make run SCRIPT=examples/smoke-test.js` 的簡寫。`K6_OUT` 已寫在 compose 的 `environment` 裡，不需每次手動帶 `--out`。
- **InfluxDB retention policy 靠 init script，不是單純 env var**：官方 image 的 `INFLUXDB_DB` 只負責建库；retention policy 天數需要靠 `influxdb/init/01-create-retention-policy.sh`（會被官方 entrypoint 用 `. "$f"` source 執行，執行時機在 `INFLUXDB_DB` 建库「之後」）用 `$INFLUX_CMD` 執行 `CREATE RETENTION POLICY`。這個 script **只在資料目錄第一次初始化時**跑，改 `.env` 的 `INFLUXDB_RETENTION_DAYS` 後要 `make clean` 才會生效（見 README「Retention policy 如何調整」）。
- **Grafana provisioning 全部是檔案**：`grafana/provisioning/datasources/influxdb.yml`（datasource，`database` 欄位用 `${INFLUXDB_DB}` 從 grafana 容器環境變數展開）+ `grafana/provisioning/dashboards/dashboard-provider.yml`（指到 `grafana/dashboards/`）。`docker compose down -v` 後重新 `up`，設定會自動恢復（已實測驗證）。
- **Dashboard 選用 grafana.com ID 23337**，不是最常見搜到的 14801 —— 14801 用了 Grafana 12 起已移除的 Angular 面板與需要另外安裝的第三方外掛，跟 `grafana/grafana:13.1.0` 不相容。23337 全部用原生現行面板，且明確標註支援 InfluxDB 1.x。**下載下來的原始 JSON 有一個坑**：內建的 `${DS_INFLUXDB_K6}` 是給 Grafana「Import 精靈」用的佔位符，走檔案 provisioning 不會被自動替換，已手動全部取代成 dashboard 自己的 `${DataSource}` 範本變數（型別 datasource，會自動抓到 provisioning 出來的 InfluxDB）。**之後如果要換 dashboard 版本或換一顆新的 dashboard，記得檢查有沒有同樣的 `${DS_xxx}` 佔位符要處理。**

## 指令介面（Makefile，已驗證可用）

- `make up`：啟動 influxdb + grafana
- `make down`：停止並保留資料
- `make clean`：停止並清除 volume
- `make smoke`：執行 `examples/smoke-test.js` 驗證整套 pipeline
- `make run SCRIPT=path/to/script.js`：執行指定腳本，輸出到 InfluxDB

## 環境變數（`.env.example`）

`INFLUXDB_DB`（預設 `k6`）、`INFLUXDB_RETENTION_DAYS`（預設 `30`）、`GRAFANA_ADMIN_PASSWORD`（預設 `admin`，正式環境務必更改）、`GRAFANA_PORT`（預設 `3000`）、`INFLUXDB_PORT`（預設 `8086`）。實際使用前需 `cp .env.example .env`。

## 共用開發主機注意事項

這台機器上可能同時跑著跟本專案無關的容器（曾遇過一個無關的 `grafana` 容器長期佔用 `grafana` 這個名字，跑在 host port 9300）。因此 `docker-compose.yml` **刻意不設定 `container_name`**，讓 Compose 用專案前綴（`k6-observability-stack-<service>-1`）自動命名，避免跟其他專案的容器衝突。修改 compose 檔時不要重新加回固定的 `container_name`。

## 版本更新注意事項

`influxdb:1.8.10`、`grafana/grafana:13.1.0`、`grafana/k6:1.8.0` 是 2026-07 透過 Docker Hub API 實際查證存在的 tag（不是憑記憶猜的）。之後若要升版，用同樣方式查證：
```
curl -s "https://hub.docker.com/v2/repositories/<namespace>/<repo>/tags/<tag>"
```
回傳 200 且有 `tag_last_pushed` 代表 tag 真實存在。InfluxDB 1.8 系列已停止開發，預期不會再有新 patch。
