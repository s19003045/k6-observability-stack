# k6-observability-stack

可重用、與被測系統解耦的壓力測試觀測性基礎設施：一個獨立的 Docker Compose 堆疊，包含 k6（壓測引擎）、InfluxDB v1.8（時序資料庫）、Grafana（視覺化儀表板）。這個 repo **不含**任何業務邏輯——不含壓測腳本、不含被測應用程式、不負責 CI/CD pipeline，只提供可被任意數量的其他 project 透過 Docker external network 接入使用的觀測性介面。

完整規格見 [`docs/k6-observability-stack-SPEC.md`](docs/k6-observability-stack-SPEC.md)，架構細節與已知取捨見 [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)。

## 快速開始

```bash
cp .env.example .env

make up      # 啟動 influxdb + grafana
make smoke   # 執行內建 smoke test，打 https://test.k6.io 並把結果寫進 InfluxDB
```

`make smoke` 執行完成後，打開瀏覽器：

- Grafana：http://localhost:3000（帳號 `admin`，密碼為 `.env` 裡的 `GRAFANA_ADMIN_PASSWORD`，預設 `admin`）
- 左側選單 → Dashboards → `k6` 資料夾 → **Advanced k6 Load Test Monitoring Dashboard by Dinesh Raja**
- InfluxDB datasource 已經透過 provisioning 自動建立好，不需要手動新增；應該可以直接看到剛剛 smoke test 的 VU 數、`http_req_duration` 等資料

## 如何從外部 app repo 接入

其他 project（例如你的 app repo）在自己的 `docker-compose.yml`（或 `docker-compose.override.yml`）中加入本 stack 建立的 external network，讓 k6 可以透過 Docker DNS 用 service name 打到你的 app：

```yaml
services:
  your-app:
    build: .
    networks:
      - k6-observability-net

networks:
  k6-observability-net:
    external: true
    name: k6-observability-net
```

完整可執行的範例見 [`examples/docker-compose.example-app-integration.yml`](examples/docker-compose.example-app-integration.yml)。

接入步驟：

1. 在這個 repo 目錄下 `make up`，先建立好 network 與 influxdb/grafana
2. 在你的 app repo 加入上面的 `networks` 設定，`docker compose up -d` 啟動你的 app
3. 在你的壓測腳本裡把 base URL 設成 `http://your-app:<port>`（`your-app` 換成你在 compose 裡宣告的 service name）
4. 把腳本放進這個 repo 的 `./scripts/` 資料夾，執行 `make run SCRIPT=scripts/你的腳本.js`

兩邊（本 stack 與被測 app）各自獨立 `docker compose up`，透過 named external network 互通，互不干擾生命週期。

## 撰寫並執行自己的壓測腳本

把腳本放進 `./scripts/`（此資料夾會掛載進 k6 容器的 `/scripts`），然後：

```bash
make run SCRIPT=scripts/你的腳本.js
```

`SCRIPT` 是相對於這個 repo 根目錄的路徑；`./examples` 也同樣掛載進容器的 `/examples`，所以 `make smoke` 其實就是 `make run SCRIPT=examples/smoke-test.js` 的簡寫。k6 執行時會自動把結果輸出到 InfluxDB（透過 compose 檔裡已設定好的 `K6_OUT` 環境變數），不需要每次手動打完整的 `k6 run --out influxdb=...` 指令。

## Retention Policy 如何調整

InfluxDB 的 retention policy 由 `.env` 裡的 `INFLUXDB_RETENTION_DAYS` 控制（預設 `30` 天），超過這個天數的資料會被自動清除。

調整方式：

1. 修改 `.env` 裡的 `INFLUXDB_RETENTION_DAYS`
2. 這個值只在 InfluxDB **第一次初始化資料目錄時**套用（見 `influxdb/init/01-create-retention-policy.sh`）。若 influxdb 已經跑過一次，改 `.env` 不會自動生效，需要 `make clean`（清空 volume）後 `make up` 重新初始化；或手動連進 InfluxDB 執行：
   ```
   ALTER RETENTION POLICY "k6_retention" ON "k6" DURATION <N>d REPLICATION 1 DEFAULT
   ```

## 已知限制

- **InfluxDB v1 已進入維護模式**：InfluxData 已將開發重心轉往新版本，v1.x 系列只接受安全性修補。這是本 repo 刻意的技術選型（v1 對 k6 官方/社群 dashboard 的 schema 相容性最成熟、設定最少），但若未來要遷移到 InfluxDB v2/v3 或改用 Prometheus remote write，**dashboard 需要整份替換**——本 repo 內建的 dashboard 直接寫死 InfluxQL query，與 Flux 或 PromQL 完全不相容。
- **內建 dashboard 並非 k6 官方原生模板**：市集上最知名的 k6 官方社群 dashboard（ID 14801）使用了 Grafana 12 起已移除的 Angular 面板與第三方外掛，與本 repo 選用的 Grafana 13.1.0 不相容；改用相容性較好的 ID 23337，並手動修正了它內建的 datasource 佔位符（`${DS_INFLUXDB_K6}` → `${DataSource}`）才能在檔案 provisioning 下正常運作。詳細原因見 [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md#已知問題與相容性取捨)。
- 不含容器資源監控（cAdvisor / node-exporter）、多環境設定切換、Grafana 多使用者權限管理，也不含 CI/CD pipeline 設定——這些都是刻意排除的非目標，細節見 SPEC 文件 §8。
