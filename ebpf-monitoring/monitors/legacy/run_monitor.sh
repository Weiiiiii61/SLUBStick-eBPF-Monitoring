#!/bin/bash
# 用法：bash run_monitor.sh <off|light|detailed> <秒數> <run_id>
# 例如：bash run_monitor.sh light 10 E3_idle_01
# 輸出放在 ~/groupB_data/，檔名 <run_id>_<模式>.*
set -u
MODE=${1:?模式：off|light|detailed}
SEC=${2:?秒數}
RID=${3:?run_id}
DIR=$(cd "$(dirname "$0")" && pwd)
OUT=$HOME/groupB_data
mkdir -p "$OUT"
BASE="$OUT/${RID}_${MODE}"

{
  echo "run_id=$RID"
  echo "mode=$MODE"
  echo "seconds=$SEC"
  echo "start=$(date -Is)"
  echo "kernel=$(uname -r)"
  echo "bpftrace=$(bpftrace --version 2>/dev/null)"
} > "$BASE.meta.txt"

sudo -v || exit 1
case "$MODE" in
  off)
    sleep "$SEC"
    ;;
  light)
    sudo timeout -s INT "$SEC" bpftrace "$DIR/light.bt" > "$BASE.raw.txt" 2> "$BASE.err.txt"
    python3 "$DIR/light_to_csv.py" "$BASE.raw.txt" "$BASE"
    ;;
  detailed)
    echo "ts_ns,event,pid,comm,bytes_req,bytes_alloc,order,call_site,addr" > "$BASE.csv"
    sudo timeout -s INT "$SEC" bpftrace "$DIR/detailed.bt" 2> "$BASE.err.txt" \
      | grep -E '^[0-9]' >> "$BASE.csv"
    echo "$(($(wc -l < "$BASE.csv") - 1)) 筆事件 -> $BASE.csv"
    ;;
  *)
    echo "未知模式：$MODE"; exit 1;;
esac
echo "end=$(date -Is)" >> "$BASE.meta.txt"
echo "完成，輸出在 $OUT"
