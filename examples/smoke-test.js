// Smoke test：驗證整套 k6 + InfluxDB + Grafana pipeline 是否正常運作。
// 這不是正式測試腳本，僅用於 `make smoke`。
import http from 'k6/http';
import { check, sleep } from 'k6';

export const options = {
  vus: 5,
  duration: '30s',
};

export default function () {
  const res = http.get('https://test.k6.io');
  check(res, {
    'status is 200': (r) => r.status === 200,
  });
  sleep(1);
}
