#!/bin/bash
# Runs INSIDE the client: N users press Pay at the same moment. usage: _user.sh <users> <client attempts>
# Each user is a naive client: on a 5xx it simply tries again at once, with a NEW Idempotency-Key each time.
users=$1 attempts=$2
user() {
  for a in $(seq 1 "$attempts"); do
    code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 30 -X POST https://api.example.com/v1/payments \
      -H 'Content-Type: application/json' -H "Idempotency-Key: storm-$(date +%s%N)-$RANDOM" -d '{"amount_minor": 100, "currency": "INR"}')
    [ "${code:0:1}" = 5 ] || break
  done
  echo "$code"
}
for u in $(seq 1 "$users"); do user & done
wait
