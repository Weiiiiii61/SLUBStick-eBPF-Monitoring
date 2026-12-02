#!/usr/bin/env python3
"""把 light.bt 的原始輸出轉成 CSV。
用法：python3 light_to_csv.py <raw.txt> <輸出前綴>
產生：<前綴>.csv（每秒一列計數）、<前綴>_sizehist.csv（整段時間 kmalloc 大小分布，各秒加總）
"""
import csv
import re
import sys

NAMES = ["kmalloc", "kfree", "page_alloc", "page_free"]
UNITS = {"": 1, "K": 1024, "M": 1024 ** 2, "G": 1024 ** 3}


def to_num(s):
    m = re.match(r"(\d+)([KMG]?)$", s)
    return int(m.group(1)) * UNITS[m.group(2)] if m else 0


def main(raw, base):
    rows, hist = [], {}
    cur, in_hist = None, False
    with open(raw) as f:
        for line in f:
            line = line.rstrip("\n")
            if line == "TOCK":              # 這一秒結束，之後的內容忽略
                cur, in_hist = None, False
                continue
            m = re.match(r"TICK (\d+)$", line)
            if m:
                cur = {"ts_ns": int(m.group(1)), **{n: 0 for n in NAMES}}
                rows.append(cur)
                in_hist = False
                continue
            if cur is None:
                continue
            m = re.match(r"@(\w+): (\d+)$", line)
            if m and m.group(1) in NAMES:
                cur[m.group(1)] = int(m.group(2))
                continue
            if line.startswith("@size:"):
                in_hist = True
                continue
            if in_hist:
                m = re.match(r"\[([^,\]]+)(?:, ([^)]+)\)|\])\s+(\d+) \|", line)
                if m:
                    key = (m.group(1), m.group(2) or m.group(1))
                    hist[key] = hist.get(key, 0) + int(m.group(3))

    with open(base + ".csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["ts_ns"] + NAMES)
        for r in rows:
            w.writerow([r["ts_ns"]] + [r[n] for n in NAMES])
    with open(base + "_sizehist.csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["bucket_lo", "bucket_hi", "count"])
        for (lo, hi), c in sorted(hist.items(), key=lambda kv: to_num(kv[0][0])):
            w.writerow([lo, hi, c])
    print(f"{len(rows)} 秒資料、{len(hist)} 個大小區間 -> {base}.csv, {base}_sizehist.csv")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
