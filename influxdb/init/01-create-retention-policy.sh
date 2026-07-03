#!/bin/bash
# 由官方 influxdb entrypoint (init-influxdb.sh) 以 `. "$f"` source 執行，
# 執行時機在 INFLUXDB_DB 建立資料庫「之後」，且只在資料目錄第一次初始化時觸發。
# 此腳本沿用 entrypoint 已備妥的 $INFLUX_CMD（含 auth 設定）與 $INFLUXDB_DB。

RETENTION_DAYS="${INFLUXDB_RETENTION_DAYS:-30}"

$INFLUX_CMD "CREATE RETENTION POLICY \"k6_retention\" ON \"${INFLUXDB_DB}\" DURATION ${RETENTION_DAYS}d REPLICATION 1 DEFAULT"
