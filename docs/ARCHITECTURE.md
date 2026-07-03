# 架構說明

補充 [k6-observability-stack-SPEC.md](./k6-observability-stack-SPEC.md) 的實作細節，說明資料流向、元件間關係與已知取捨。完整規格與驗收標準以 SPEC 文件為準。

## 元件與版本

| 服務 | Image | 角色 |
|---|---|---|
| `influxdb` | `influxdb:1.8.10` | 儲存 k6 測試產生的時序 metrics |
| `grafana` | `grafana/grafana:13.1.0` | 視覺化 InfluxDB 中的資料 |
| `k6` | `grafana/k6:1.8.0` | 執行壓力測試，即時把結果寫入 InfluxDB |

三者都在 `k6-observability-net` 這個 named external network 內，讓外部 app repo 也能加入同一個 network 被 k6 打到。

## 資料流向

```
[外部 app 容器]  <----HTTP 請求----  [k6 容器]
                                        |
                                        | k6 執行時透過 K6_OUT / --out
                                        | 即時寫入 metrics（VU 數、
                                        | http_req_duration、checks...）
                                        v
                                  [InfluxDB 1.8]
                                  database: k6（可由 INFLUXDB_DB 調整）
                                        |
                                        | Grafana 以 InfluxDB datasource
                                        | 執行 InfluxQL 查詢
                                        v
                                   [Grafana]
                              瀏覽器開啟 dashboard 即時觀察
```

k6 本身不常駐（見下方「k6 服務為 on-demand」），influxdb 與 grafana 則以 `make up` 常駐執行。

## k6 服務為 on-demand，而非常駐服務

`docker-compose.yml` 中 `k6` 服務被標記為 `profiles: ["tools"]`，因此 `docker compose up`（`make up`）**不會**啟動它。這是刻意設計：k6 是「執行一次壓測就結束」的一次性程序，不像 influxdb/grafana 是需要一直運行的服務。

`make smoke` 與 `make run SCRIPT=...` 底層都是用 `docker compose run --rm k6 run <script>`，Compose 允許明確指定的服務忽略 profile 限制直接執行，執行完自動移除容器（`--rm`）。

腳本路徑的掛載規則：`./scripts` 掛載進容器 `/scripts`，`./examples` 掛載進容器 `/examples`。因此 `make run SCRIPT=scripts/foo.js` 會在容器內執行 `/scripts/foo.js`；`make run SCRIPT=examples/smoke-test.js` 對應 `/examples/smoke-test.js`。

k6 的輸出目標（`K6_OUT=influxdb=http://influxdb:8086/<db>`）已經寫在 compose 檔的 `environment` 裡，因此指令不需要每次手動帶 `--out`。

## Grafana provisioning 如何運作

- **Datasource**（`grafana/provisioning/datasources/influxdb.yml`）：容器啟動時 Grafana 自動讀取此 YAML 建立 InfluxDB datasource，`database` 欄位用 `${INFLUXDB_DB}` 從 grafana 容器的環境變數展開（Grafana provisioning 檔案原生支援 `$VAR`/`${VAR}` 展開）。
- **Dashboard provider**（`grafana/provisioning/dashboards/dashboard-provider.yml`）：告訴 Grafana 去讀取 `/var/lib/grafana/dashboards`（對應本機 `grafana/dashboards/`）底下的所有 dashboard JSON，放進 `k6` 這個 folder。
- 因為兩者都是檔案，不依賴任何手動點擊，所以 `docker-compose down -v` 清空 volume 後重新 `up`，Grafana 的介面設定會自動恢復（實際測試資料會遺失，這是預期行為）。

## 已知問題與相容性取捨

### 為什麼 dashboard 選用 `grafana.com/dashboards/23337` 而非官方常見的 `14801`

規格要求查證「k6 官方 dashboard 在市集的目前有效 ID 與其對 InfluxDB v1 schema 的相容性」。查證過程與結論如下：

- 最常見、搜尋度最高的社群 k6 + InfluxDB dashboard 是 **ID 14801**（"K6 Dashboard"），但它建立於 2021 年，內部使用 Grafana 舊版 Angular-based 的 `graph` 面板，其中一個面板甚至依賴需要另外安裝的第三方 Angular plugin `blackmirror1-singlestat-math-panel`。Grafana 12（[2025-05 起](https://grafana.com/whats-new/2025-05-05-removal-of-angular/)）已經完全移除 Angular 支援，本 repo 選用的 `grafana/grafana:13.1.0` 屬於移除之後的版本，該面板會無法運作（外掛不存在，直接報錯或空白）。
- 其後繼版本 **ID 20270**（"K6 Dashboard 14801"，2024 更新）拿掉了那個第三方外掛面板，但仍混用了幾個舊的 `graph` 面板類型。
- 最終選用 **ID 23337**（"Advanced k6 Load Test Monitoring Dashboard by Dinesh Raja"，2025-04 更新），內部只使用 Grafana 現行原生面板（`stat`、`timeseries`、`table`、`row`），schemaVersion 41，且描述明確標註「InfluxDB 1.x OSS exporter」，與本 repo 的技術選型一致。

實際部署驗證：在 `grafana/grafana:13.1.0` 上載入此 dashboard 沒有出現面板錯誤，透過 Grafana datasource proxy 對 `http_req_duration` 執行查詢可正確拿到資料（見 README 快速開始一節的驗證方式）。

### 手動修正：`${DS_INFLUXDB_K6}` 佔位符

從 grafana.com 下載的 dashboard JSON 內建一組 `__inputs`（`DS_INFLUXDB_K6`），這是設計給 Grafana **互動式「Import dashboard」精靈**使用的佔位符——使用者在精靈裡選擇要套用的 datasource 後，精靈才會把 `${DS_INFLUXDB_K6}` 換成實際 datasource UID。

但本 repo 是透過檔案 provisioning 自動載入 dashboard，**不會經過那個精靈**，`${DS_INFLUXDB_K6}` 不會被自動替換，會導致部分面板（例如 Virtual Users 底下的 query target）抓不到 datasource。

修正方式：已將 `grafana/dashboards/k6-load-testing-results.json` 內所有 `${DS_INFLUXDB_K6}` 字串取代為 `${DataSource}`——後者是這個 dashboard 內建的 datasource 型別範本變數（`query: "influxdb"`），Grafana 載入時會自動抓到本 repo provisioning 出來的 InfluxDB datasource，不需要使用者手動選擇。`__inputs` 區塊本身留著沒有刪除，純粹是失效的中繼資料，不影響 file provisioning 的行為。

### InfluxDB v1 已進入維護模式

InfluxData 官方已將開發重心轉往新版本，v1.x 系列只接受安全性修補，`influxdb:1.8.10`（2024-10 發布）預期不會再有新的 patch。這是本 repo 明知的技術取捨（見 SPEC §9），若未來要遷移到 InfluxDB v2/v3 或改用 Prometheus remote write，**dashboard 需要整份替換**（本 repo 內的 dashboard JSON 直接寫死 InfluxQL query，schema 與查詢語法都與 v2/v3 的 Flux 或 Prometheus PromQL 不相容）。

## 未來擴充方向（超出本 repo 範圍，不需實作）

以下項目在 SPEC §8 中被明確列為非目標，記錄於此僅供未來需要時參考：

- **容器資源監控**：加入 cAdvisor / node-exporter，讓 Grafana 同時看到壓測期間的 CPU/Memory/Network，而不只是 k6 回報的應用層指標。
- **Prometheus remote write 輸出**：k6 原生支援 `--out experimental-prometheus-rw`，若未來要脫離 InfluxDB v1，可以考慮改用 Prometheus + Mimir/Thanos 之類的長期儲存方案，但需要同步更換 dashboard（Prometheus 的 metric 命名與 label 慣例與 InfluxDB 完全不同）。
- **多環境設定切換**（dev/staging/prod）：目前只有單一 `.env`，若需要多環境，可考慮用多個 `.env.*` 檔搭配 `docker compose --env-file` 指定。
- **Grafana 多使用者 / 權限管理**：目前只有單一 admin 帳號，透過 `GRAFANA_ADMIN_PASSWORD` 環境變數設定。
