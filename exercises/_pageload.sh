#!/bin/bash
# Runs INSIDE the client: one "page load" = N objects of KB kilobytes, fetched in parallel by curl.
# usage: _pageload.sh <curl protocol flag> <objects> <kb>
# prints: <milliseconds> <protocols seen, comma-separated> <connections opened>
flag=$1 n=$2 kb=$3
cfg=$(mktemp)
for i in $(seq 1 "$n"); do
  printf 'url = "https://api.example.com/v1/blob?kb=%s&i=%s"\noutput = "/dev/null"\n' "$kb" "$i" >> "$cfg"
done
s=$(date +%s%N)
curl -sS "$flag" --parallel --parallel-max 6 -K "$cfg" -w '%{http_version} %{num_connects}\n' > "$cfg.out" 2>"$cfg.err"
e=$(date +%s%N)
echo "$(( (e - s) / 1000000 )) $(cut -d' ' -f1 "$cfg.out" | sort -u | paste -sd, -) $(awk '{s+=$2} END{print s+0}' "$cfg.out")"
