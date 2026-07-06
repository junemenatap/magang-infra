#!/bin/bash

API_TOKEN=$(ansible-vault view ansible/vault.yml --vault-password-file ansible/.vault_pass | grep vault_dyna_puller | awk '{print $2}' | tr -d '"')
DT_URL=DT_URL=$(ansible-vault view ansible/vault.yml --vault-password-file ansible/.vault_pass | grep vault_dyna_url | awk '{print $2}' | tr -d '"')
WEB=DT_URL=$(ansible-vault view ansible/vault.yml --vault-password-file ansible/.vault_pass | grep vault_dyna_web_id | awk '{print $2}' | tr -d '"')
DUMMY=DT_URL=$(ansible-vault view ansible/vault.yml --vault-password-file ansible/.vault_pass | grep vault_dyna_dummy_id | awk '{print $2}' | tr -d '"')
RECEIPT=DT_URL=$(ansible-vault view ansible/vault.yml --vault-password-file ansible/.vault_pass | grep vault_dyna_receipt_id | awk '{print $2}' | tr -d '"')
DATE=$(date +%Y%m%d_%H%M%S)
OUTPUT_DIR="dynatrace_export_$DATE"
mkdir -p $OUTPUT_DIR

echo "Fetching Dynatrace metrics... saving to $OUTPUT_DIR/"

# ─────────────────────────────────────────────
# HELPER FUNCTION
# ─────────────────────────────────────────────
fetch_metric() {
  local SELECTOR=$1
  curl -s "$DT_URL/api/v2/metrics/query" \
    -H "Authorization: Api-Token $API_TOKEN" \
    --data-urlencode "metricSelector=$SELECTOR" \
    --data-urlencode "resolution=1h" \
    --data-urlencode "from=now-24h" \
    -G
}

combine_to_csv() {
  local FILE=$1
  local HEADER=$2
  local REQ=$3
  local FAIL=$4
  local RESP=$5

  echo "$HEADER" > $FILE
  jq -r -n \
    --argjson req "$REQ" \
    --argjson fail "$FAIL" \
    --argjson resp "$RESP" '
    ($req.result[0].data[0] // {timestamps:[], values:[]}) as $r |
    range($r.timestamps | length) |
    . as $i |
    [
      $r.timestamps[$i],
      ($r.timestamps[$i]/1000 | strftime("%Y-%m-%d %H:%M:%S")),
      ($r.values[$i] // 0),
      (($fail.result[0].data[0].values[$i] // 0)),
      (($resp.result[0].data[0].values[$i] // 0) / 1000 | . * 100 | round / 100)
    ] | @csv' >> $FILE
}

# ─────────────────────────────────────────────
# 1. WEB SERVICE METRICS
# ─────────────────────────────────────────────
echo "Fetching web service metrics..."

WEB_REQ=$(fetch_metric "builtin:service.request.count:filter(eq(dt.entity.service,$WEB)):splitBy():sum")
WEB_FAIL=$(fetch_metric "builtin:service.request.failure_count:filter(eq(dt.entity.service,$WEB)):splitBy():sum")
WEB_RESP=$(fetch_metric "builtin:service.request.response_time:filter(eq(dt.entity.service,$WEB)):splitBy():avg")

combine_to_csv \
  "$OUTPUT_DIR/web_service.csv" \
  "timestamp,timestamp_readable,request_count,failure_count,response_time_ms" \
  "$WEB_REQ" "$WEB_FAIL" "$WEB_RESP"

echo "  -> web_service.csv done"

# ─────────────────────────────────────────────
# 2. DUMMY SERVICE METRICS
# ─────────────────────────────────────────────
echo "Fetching dummy service metrics..."

DUMMY_REQ=$(fetch_metric "builtin:service.request.count:filter(eq(dt.entity.service,$DUMMY)):splitBy():sum")
DUMMY_FAIL=$(fetch_metric "builtin:service.request.failure_count:filter(eq(dt.entity.service,$DUMMY)):splitBy():sum")
DUMMY_RESP=$(fetch_metric "builtin:service.request.response_time:filter(eq(dt.entity.service,$DUMMY)):splitBy():avg")

combine_to_csv \
  "$OUTPUT_DIR/dummy_service.csv" \
  "timestamp,timestamp_readable,request_count,failure_count,response_time_ms" \
  "$DUMMY_REQ" "$DUMMY_FAIL" "$DUMMY_RESP"

echo "  -> dummy_service.csv done"

# ─────────────────────────────────────────────
# 3. RECEIPT SERVICE METRICS
# ─────────────────────────────────────────────
echo "Fetching receipt service metrics..."

RECEIPT_REQ=$(fetch_metric "builtin:service.request.count:filter(eq(dt.entity.service,$RECEIPT)):splitBy():sum")
RECEIPT_FAIL=$(fetch_metric "builtin:service.request.failure_count:filter(eq(dt.entity.service,$RECEIPT)):splitBy():sum")
RECEIPT_RESP=$(fetch_metric "builtin:service.request.response_time:filter(eq(dt.entity.service,$RECEIPT)):splitBy():avg")

combine_to_csv \
  "$OUTPUT_DIR/receipt_service.csv" \
  "timestamp,timestamp_readable,request_count,failure_count,response_time_ms" \
  "$RECEIPT_REQ" "$RECEIPT_FAIL" "$RECEIPT_RESP"

echo "  -> receipt_service.csv done"

# ─────────────────────────────────────────────
# 4. HOST METRICS (GCP VM)
# ─────────────────────────────────────────────
echo "Fetching host metrics..."

HOST_CPU=$(fetch_metric "builtin:host.cpu.usage:splitBy(dt.entity.host):avg")
HOST_MEM=$(fetch_metric "builtin:host.mem.usage:splitBy(dt.entity.host):avg")
HOST_NET_IN=$(fetch_metric "builtin:host.net.nic.bytes_rx:splitBy(dt.entity.host):sum")
HOST_NET_OUT=$(fetch_metric "builtin:host.net.nic.bytes_tx:splitBy(dt.entity.host):sum")

echo "timestamp,timestamp_readable,cpu_percent,memory_percent,network_in_bytes,network_out_bytes" > $OUTPUT_DIR/host_metrics.csv
jq -r -n \
  --argjson cpu "$HOST_CPU" \
  --argjson mem "$HOST_MEM" \
  --argjson netin "$HOST_NET_IN" \
  --argjson netout "$HOST_NET_OUT" '
  ($cpu.result[0].data[0] // {timestamps:[], values:[]}) as $r |
  range($r.timestamps | length) |
  . as $i |
  [
    $r.timestamps[$i],
    ($r.timestamps[$i]/1000 | strftime("%Y-%m-%d %H:%M:%S")),
    (($cpu.result[0].data[0].values[$i] // 0) | . * 100 | round / 100),
    (($mem.result[0].data[0].values[$i] // 0) | . * 100 | round / 100),
    ($netin.result[0].data[0].values[$i] // 0),
    ($netout.result[0].data[0].values[$i] // 0)
  ] | @csv' >> $OUTPUT_DIR/host_metrics.csv

echo "  -> host_metrics.csv done"

# ─────────────────────────────────────────────
# 5. CONTAINER METRICS
# ─────────────────────────────────────────────
echo "Fetching container metrics..."

CONT_CPU=$(fetch_metric "builtin:containers.cpu.usagePercent:splitBy(dt.entity.container_group_instance):avg")
CONT_MEM=$(fetch_metric "builtin:containers.memory.usagePercent:splitBy(dt.entity.container_group_instance):avg")

echo "timestamp,timestamp_readable,container,cpu_percent,memory_percent" > $OUTPUT_DIR/container_metrics.csv
jq -r -n \
  --argjson cpu "$CONT_CPU" \
  --argjson mem "$CONT_MEM" '
  $cpu.result[0].data[] as $d |
  range($d.timestamps | length) |
  . as $i |
  [
    $d.timestamps[$i],
    ($d.timestamps[$i]/1000 | strftime("%Y-%m-%d %H:%M:%S")),
    $d.dimensions[0],
    (($d.values[$i] // 0) | . * 100 | round / 100),
    (($mem.result[0].data[] | select(.dimensions[0] == $d.dimensions[0]) | .values[$i]) // 0 | . * 100 | round / 100)
  ] | @csv' >> $OUTPUT_DIR/container_metrics.csv

echo "  -> container_metrics.csv done"

# ─────────────────────────────────────────────
# 6. ACTIVE PROBLEMS
# ─────────────────────────────────────────────
echo "Fetching active problems..."

PROBLEMS=$(curl -s "$DT_URL/api/v2/problems?problemSelector=status(OPEN)&from=now-24h" \
  -H "Authorization: Api-Token $API_TOKEN")

echo "problem_id,title,severity,status,start_time,affected_entities" > $OUTPUT_DIR/problems.csv
echo "$PROBLEMS" | jq -r '.problems[] | [
  .problemId,
  .title,
  .severityLevel,
  .status,
  (.startTime/1000 | strftime("%Y-%m-%d %H:%M:%S")),
  (.affectedEntities | map(.name) | join(";"))
] | @csv' >> $OUTPUT_DIR/problems.csv

echo "  -> problems.csv done"

# ─────────────────────────────────────────────
echo ""
echo "All done. Files saved to $OUTPUT_DIR/"
ls -lh $OUTPUT_DIR/
