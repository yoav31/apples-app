#!/usr/bin/env bash
# Checks that the running stack works as required.
# Usage: ./scripts/test.sh   (the stack must already be running)
set -euo pipefail
cd "$(dirname "$0")/.."

URL="${APP_URL:-http://localhost:${APP_PORT:-8088}}"
FAILED=0

pass() { echo -e "  \033[32mPASS\033[0m $*"; }
fail() { echo -e "  \033[31mFAIL\033[0m $*"; FAILED=1; }

# Test 1: the health endpoint answers through the load balancer
if [ "$(curl -s "$URL/health")" = "OK" ]; then
  pass "health endpoint returns OK"
else
  fail "health endpoint did not return OK"
fi

# Test 2: the page shows the number of apples that is in the database
DB_QTY=$(docker compose exec -T mongo mongosh fruitsdb --quiet \
  --eval 'db.fruits.findOne({name: "apples"}).qty')
PAGE_QTY=$(curl -s "$URL" | sed -n 's/.*<b id="apples">\([0-9]*\)<\/b>.*/\1/p')

if [ -n "$PAGE_QTY" ] && [ "$PAGE_QTY" = "$DB_QTY" ]; then
  pass "page shows $PAGE_QTY apples, same as the database ($DB_QTY)"
else
  fail "page shows '$PAGE_QTY' apples but the database has '$DB_QTY'"
fi

# Test 3: every component runs in its own container
RUNNING=$(docker compose ps --status running --services | sort | tr '\n' ' ')
MISSING=""
for svc in haproxy app1 app2 mongo; do
  if ! echo " $RUNNING" | grep -q " $svc "; then
    MISSING="$MISSING $svc"
  fi
done
if [ -z "$MISSING" ]; then
  pass "containers running: $RUNNING"
else
  fail "container(s) not running:$MISSING (running: $RUNNING)"
fi

# Test 4: the load balancer spreads requests over both app containers
SERVERS=$(for i in $(seq 1 10); do
  curl -s "$URL" | sed -n 's/.*Served by container: \([a-z0-9]*\).*/\1/p'
done | sort -u | wc -l)
if [ "$SERVERS" -ge 2 ]; then
  pass "load balancer used $SERVERS different app containers in 10 requests"
else
  fail "load balancer used only $SERVERS app container(s)"
fi

# Test 5: the database is not exposed to the host
if curl -s --max-time 2 http://localhost:27017 >/dev/null 2>&1; then
  fail "MongoDB port 27017 is reachable from the host"
else
  pass "MongoDB is not exposed outside the Docker network"
fi

if [ "$FAILED" -eq 0 ]; then
  echo -e "\n\033[32mAll tests passed.\033[0m"
else
  echo -e "\n\033[31mSome tests failed.\033[0m"
  exit 1
fi
