# k6-observability-stack 專案規格書

## 0. 文件目的

本文件提供給 AI coding agent，作為建置 `k6-observability-stack` repository 的開發依據。目標是產出一套**可重用、與被測系統解耦**的壓力測試觀測性基礎設施，之後可被任意數量的其他 project 透過 Docker external network 接入使用。

請嚴格依照本文件的範圍與非目標執行，若規格不明確之處，優先選擇「最小可行、之後可擴充」的實作方式，並在 README 中記錄假設。

---

## 1. 專案定位與範圍

### 1.1 這個 repo 是什麼

一套獨立的 Docker Compose 堆疊，包含：

- **k6**：壓力測試執行引擎
- **InfluxDB v1.8**：時序資料庫，儲存 k6 測試結果
- **Grafana**：視覺化儀表板

### 1.2 這個 repo 不是什麼

- 不包含任何特定 project 的壓測腳本（.js/.ts test script）
- 不包含被測試的目標應用程式（app 本身）
- 不負責 CI/CD 整合邏輯（僅提供可被 CI 呼叫的介面）

### 1.3 使用模式

其他 project（例如 app repo）會在自己的 `docker-compose.override.yml` 中宣告加入本 repo 建立的 external network，並將自己的壓測腳本掛載進 k6 容器執行。本 repo 與被測 app **各自獨立 `docker-compose up`**，透過 named external network 互通。

---

## 2. 架構與元件規格

### 2.1 服務清單

| 服務 | Image | 用途 |
|---|---|---|
| `influxdb` | `influxdb:1.8` | 儲存 k6 metrics |
| `grafana` | `grafana/grafana:latest`（釘選明確版號，不用 latest） | 視覺化 |
| `k6` | `grafana/k6:latest`（釘選明確版號） | 執行壓測，透過 volume 掛載外部腳本 |

> 版本號請 agent 在實作時查詢當下穩定版並釘選（例如 `grafana/k6:0.5x.x`），不要使用 `latest`，避免不可重現的建置結果。

### 2.2 網路設計

- 建立一個 named external network，例如 `k6-observability-net`，讓外部 app repo 可以 `docker network connect` 或在自己的 compose 檔中宣告 `external: true` 加入
- `influxdb`、`grafana`、`k6` 三個服務都在此 network 內
- k6 對目標服務發送請求時，使用目標服務在該 network 中的 service name（由使用者自行在壓測腳本的 base URL 設定，不由本 repo 寫死）

### 2.3 資料持久化

- InfluxDB 資料使用 named volume 持久化（例如 `influxdb-data`）
- Grafana 的 dashboard、datasource 設定**不要**依賴手動點擊介面設定，全部透過 provisioning（見 2.5）達成 infrastructure-as-code，確保 `docker-compose down -v` 後重新 `up` 可以自動恢復可用狀態（資料本身會遺失，但介面設定不需要重新手動配置）

### 2.4 InfluxDB 設定

- 預先建立一個 database，例如 `k6`（透過環境變數 `INFLUXDB_DB` 或 init script 達成，不要求使用者手動建立）
- 設定 retention policy，避免資料無限增長（例如預設 30 天，透過環境變數或 provisioning script 可調整，並在 README 說明如何修改）

### 2.5 Grafana Provisioning

- **Datasource**：透過 provisioning YAML 自動設定 InfluxDB 為 datasource，不需手動新增
- **Dashboard**：內建至少一個 k6 官方 dashboard（k6 官方在 Grafana dashboard 市集有現成模板，agent 需查詢當前有效的 dashboard ID 或改用官方 JSON 匯出檔，並存放於 repo 的 `grafana/dashboards/` 目錄，透過 provisioning 自動載入）
- 若官方 dashboard 版本與 InfluxDB schema 有相容性問題，agent 需在 README 記錄已知問題與替代方案

### 2.6 k6 服務設計

- k6 容器**不內建**任何測試腳本，`docker-compose.yml` 中應將本地某個資料夾（例如 `./scripts` 或由使用者的外部 override 掛載）mount 進容器的 `/scripts`
- 提供一支範例 smoke test 腳本（例如打 `https://test.k6.io`），放在 `examples/smoke-test.js`，用於驗證整套 pipeline 是否正常運作，**不要**把它當作正式功能的一部分
- k6 執行時預設輸出到 InfluxDB：`k6 run --out influxdb=http://influxdb:8086/k6 /scripts/xxx.js`，此指令應寫成一個可重用的 Makefile target 或 shell script，而非要求使用者每次手打完整指令

---

## 3. 目錄結構要求

```
k6-observability-stack/
├── docker-compose.yml
├── .env.example
├── Makefile                          # 封裝常用指令
├── influxdb/
│   └── init/                         # 資料庫初始化 / retention policy script
├── grafana/
│   ├── provisioning/
│   │   ├── datasources/
│   │   │   └── influxdb.yml
│   │   └── dashboards/
│   │       └── dashboard-provider.yml
│   └── dashboards/
│       └── k6-load-testing-results.json
├── examples/
│   ├── smoke-test.js
│   └── docker-compose.example-app-integration.yml   # 示範外部 app 如何接入
├── docs/
│   └── ARCHITECTURE.md               # 補充架構說明與資料流向圖（文字描述即可）
└── README.md
```

---

## 4. Makefile / 指令介面要求

至少提供以下指令封裝，讓使用者不需要背誦完整 docker/k6 指令：

- `make up`：啟動 influxdb + grafana
- `make down`：停止並保留資料
- `make clean`：停止並清除 volume
- `make smoke`：執行 `examples/smoke-test.js` 驗證整套 pipeline
- `make run SCRIPT=path/to/script.js`：執行指定腳本並輸出到 InfluxDB

---

## 5. 環境變數（`.env.example` 需涵蓋）

- `INFLUXDB_DB`（預設 `k6`）
- `INFLUXDB_RETENTION_DAYS`（預設 `30`）
- `GRAFANA_ADMIN_PASSWORD`（預設值需在 README 提醒使用者正式使用時務必更改，不可硬編碼進 compose 檔）
- `GRAFANA_PORT`（預設 `3000`，避免與其他 project 常用的 3000 port 衝突時可調整）
- `INFLUXDB_PORT`（預設 `8086`）

---

## 6. README 必須涵蓋的內容

1. 專案目的與定位（一段話說明「這是可重用的壓測觀測性基礎設施，不含業務邏輯」）
2. 快速開始：`make up` → `make smoke` → 打開 Grafana 網址看到資料的完整步驟
3. **如何從外部 app repo 接入**：包含一份範例 `docker-compose.override.yml` 片段，示範如何加入 external network 並讓 k6 打到 app 的 service name
4. 如何撰寫自己的壓測腳本並用 `make run SCRIPT=...` 執行
5. Retention policy 如何調整
6. 已知限制（例如：InfluxDB v1 已進入維護模式，若未來要遷移到 Prometheus remote write 或 InfluxDB v2，需注意 dashboard 也要跟著換）

---

## 7. 驗收標準（agent 完成後需自行驗證）

- [ ] `make up` 後，Grafana 可透過瀏覽器存取，且 InfluxDB datasource 已自動配置完成（不需手動新增）
- [ ] `make smoke` 執行完成後，Grafana 的 k6 dashboard 可看到本次測試的資料（VU 數、http_req_duration 等）
- [ ] `make down` 後再 `make up`，Grafana 設定（datasource、dashboard）不需重新手動配置即可恢復
- [ ] `make clean` 後資料被清除，且不影響下一次 `make up` 的正常運作
- [ ] README 中「如何從外部 app repo 接入」的範例，agent 需實際建立一個最小的假 app（例如一個回傳固定 JSON 的簡單 HTTP server）驗證整個接入流程可行，而非僅憑理論撰寫

---

## 8. 非目標（Out of Scope，agent 不需實作）

- CI/CD pipeline 設定（GitHub Actions 等），本 repo 只需保證指令介面清楚到「未來」容易被 CI 呼叫
- cAdvisor / node-exporter 等容器資源監控（可在 `docs/ARCHITECTURE.md` 留一段「未來擴充方向」說明，但不需實作）
- Prometheus remote write 輸出（先以 InfluxDB v1 為主，此為刻意的技術選型，理由見下方「決策記錄」）
- 多環境（dev/staging/prod）設定切換機制
- 使用者權限管理、Grafana 多使用者設定

---

## 9. 技術決策記錄（供 agent 理解「為什麼」，避免自行更改）

- **選擇 InfluxDB v1 而非 v2 或 Prometheus**：因為 k6 官方 dashboard template 對 InfluxDB v1 的 schema 相容性最成熟、設定最少，符合「先求可跑起來，再談完整度」的階段目標。此為明確的技術取捨，不是遺漏。
- **k6 不內建測試腳本**：因為測試腳本屬於各個被測 app 的 API 契約，應該隨 app 的 repo 版本控制，不應耦合進這個共用基礎設施 repo。
- **各服務版本需釘選**：避免未來重新 clone 這個 repo 時，因為 `latest` tag 內容改變導致行為不可重現。

---

## 10. 待確認事項（agent 若遇到以下情況，請在 PR / README 中明確標註，而非自行假設後不說明）

- k6 官方 dashboard 目前於 Grafana dashboard 市集的最新可用 ID 與其對於 InfluxDB v1 schema 的相容性，需 agent 開發當下實際查證
- `grafana/k6` 與 `influxdb:1.8` 兩個 image 的當下最新穩定版號
